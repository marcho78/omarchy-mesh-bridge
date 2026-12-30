import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts

ApplicationWindow {
    id: win
    width: 1100
    height: 740
    minimumWidth: 840
    minimumHeight: 560
    visible: true
    title: "Mesh Bridge"
    color: theme.background

    Material.theme: theme.light ? Material.Light : Material.Dark
    Material.accent: theme.accent
    Material.background: theme.background
    Material.foreground: theme.foreground

    // High-contrast live theme tokens derived from Omarchy's active palette (WCAG AA+ on dark & light themes).
    readonly property color fg: theme.foreground
    readonly property color brightFg: theme.light
        ? Qt.darker(fg, 1.15)
        : Qt.tint(theme.colors.bright_foreground || fg, Qt.rgba(1, 1, 1, 0.35))
    readonly property color bg: theme.background
    readonly property color surfaceRail: theme.light
        ? Qt.tint(bg, Qt.rgba(0, 0, 0, 0.035))
        : Qt.tint(bg, Qt.rgba(1, 1, 1, 0.04))
    readonly property color surfaceCard: theme.light
        ? "#ffffff"
        : (theme.colors.lighter_background || Qt.tint(bg, Qt.rgba(1, 1, 1, 0.075)))
    readonly property color surfaceTrack: theme.light
        ? Qt.tint(bg, Qt.rgba(0, 0, 0, 0.06))
        : Qt.tint(surfaceCard, Qt.rgba(0, 0, 0, 0.32))
    readonly property color surfaceHover: Qt.rgba(brightFg.r, brightFg.g, brightFg.b, theme.light ? 0.06 : 0.08)
    readonly property color hairline: Qt.rgba(brightFg.r, brightFg.g, brightFg.b, theme.light ? 0.14 : 0.14)
    readonly property color hairlineSubtle: Qt.rgba(brightFg.r, brightFg.g, brightFg.b, theme.light ? 0.09 : 0.10)
    readonly property color textBody: Qt.rgba(brightFg.r, brightFg.g, brightFg.b, theme.light ? 0.90 : 0.92)
    readonly property color textSecondary: Qt.rgba(brightFg.r, brightFg.g, brightFg.b, theme.light ? 0.72 : 0.78)
    readonly property color textTertiary: Qt.rgba(brightFg.r, brightFg.g, brightFg.b, theme.light ? 0.60 : 0.64)
    readonly property color colorOk: theme.light ? Qt.darker(theme.colors.green || "#16a34a", 1.15) : Qt.tint(theme.colors.green || "#22c55e", Qt.rgba(1, 1, 1, 0.12))
    readonly property color colorWarn: theme.light ? Qt.darker(theme.colors.yellow || "#d97706", 1.15) : Qt.tint(theme.colors.yellow || "#f59e0b", Qt.rgba(1, 1, 1, 0.14))
    readonly property color colorDanger: theme.light ? Qt.darker(theme.colors.red || "#dc2626", 1.12) : Qt.tint(theme.colors.red || "#ef4444", Qt.rgba(1, 1, 1, 0.16))
    readonly property color modalScrim: Qt.rgba(0, 0, 0, theme.light ? 0.34 : 0.64)

    readonly property bool rightToLeft: Qt.application.layoutDirection === Qt.RightToLeft
    readonly property bool isPaused: backend.hostMode === "paused"
    readonly property bool isCapped: backend.hostMode.indexOf("profile:") === 0

    property int currentTab: backend.initialTab
    property int commandsSubTab: 0 // 0 = Allowed on LoRa, 1 = App Catalog
    property int selectedProfileIndex: 0
    property string commandsFilter: ""

    // Profile editor working state
    property string editProfileId: ""
    property string editProfileLabel: ""
    property string editProfileDesc: ""
    property var editCaps: []
    property string editModcApps: ""
    property string editModcVms: ""
    property var editAllowedTasks: []
    property bool editAllTasksWildcard: false

    // Settings working toggle state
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

    readonly property bool typing: pairDialog.opened
        || newProfileDialog.opened
        || newCmdDialog.opened
        || (activeFocusItem !== null && (activeFocusItem instanceof TextInput || activeFocusItem instanceof TextEdit))

    readonly property var navItems: [
        { glyph: "󰕮", title: qsTr("Overview"), hint: "1" },
        { glyph: "󰒃", title: qsTr("Profiles"), hint: "2" },
        { glyph: "󰀻", title: qsTr("Commands & Apps"), hint: "3" },
        { glyph: "󰐻", title: qsTr("Devices"), hint: "4" },
        { glyph: "󰒓", title: qsTr("Connections & Settings"), hint: "5" }
    ]

    function authModeIndex(mode) {
        if (mode === "pki-trusted") return 0
        if (mode === "session") return 1
        return 2
    }

    function authModeDescription(mode) {
        if (mode === "pki-trusted")
            return qsTr("PKI-encrypted DMs run routine commands with zero OTP; high-privilege actions step up.")
        if (mode === "session")
            return qsTr("Unlock once with TOTP (auth <code>), then run routine commands until timeout or logout.")
        return qsTr("Require a fresh 6-digit TOTP code before every command.")
    }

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

    function findAllowedTaskByDesktopId(desktopId) {
        const tasks = backend.tasks || []
        for (let i = 0; i < tasks.length; ++i) {
            if (tasks[i].desktopId === desktopId) return tasks[i].name
        }
        return ""
    }

    function taskSpeedDialSlot(taskName) {
        const list = backend.tasks || []
        for (let i = 0; i < list.length; ++i) {
            if (list[i].name === taskName) return i + 2
        }
        return 0
    }

    function filteredAllowedTasks() {
        const list = backend.tasks || []
        const q = commandsFilter.trim().toLowerCase()
        if (q.length === 0) return list
        const out = []
        for (let i = 0; i < list.length; ++i) {
            const t = list[i]
            if ((t.name || "").toLowerCase().indexOf(q) >= 0
                || (t.description || "").toLowerCase().indexOf(q) >= 0
                || (t.execDisplay || "").toLowerCase().indexOf(q) >= 0) {
                out.push(t)
            }
        }
        return out
    }

    function filteredDesktopApps() {
        const list = backend.desktopApps || []
        const q = commandsFilter.trim().toLowerCase()
        if (q.length === 0) return list.slice(0, 100)
        const out = []
        for (let i = 0; i < list.length; ++i) {
            const a = list[i]
            if ((a.name || "").toLowerCase().indexOf(q) >= 0
                || (a.desktopId || "").toLowerCase().indexOf(q) >= 0
                || (a.comment || "").toLowerCase().indexOf(q) >= 0) {
                out.push(a)
                if (out.length >= 100) break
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
            if (profileLabelField) profileLabelField.resetCursor()
            if (profileDescField) profileDescField.resetCursor()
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
            if (radioUrlField) radioUrlField.resetCursor()
            if (modcUrlField) modcUrlField.resetCursor()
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

            // =========================================================================
            // LEFT NAVIGATION SIDEBAR (Calm Linear / macOS System Settings Rail)
            // =========================================================================
            Rectangle {
                Layout.preferredWidth: 238
                Layout.fillHeight: true
                color: win.surfaceRail

                Rectangle {
                    anchors.top: parent.top
                    anchors.bottom: parent.bottom
                    anchors.right: parent.right
                    width: 1
                    color: win.hairline
                }

                ColumnLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 14
                    anchors.rightMargin: 14
                    anchors.topMargin: 18
                    anchors.bottomMargin: 14
                    spacing: 12

                    // Brand lockup (circular emblem + crisp title)
                    RowLayout {
                        Layout.fillWidth: true
                        Layout.leftMargin: 4
                        spacing: 10

                        Rectangle {
                            implicitWidth: 32
                            implicitHeight: 32
                            radius: 16
                            color: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, theme.light ? 0.14 : 0.16)

                            Label {
                                anchors.centerIn: parent
                                textFormat: Text.PlainText
                                text: "󰐻"
                                font.pixelSize: 16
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
                                font.pixelSize: 14
                                font.weight: Font.DemiBold
                                color: win.brightFg
                                elide: Text.ElideRight
                            }

                            Label {
                                Layout.fillWidth: true
                                textFormat: Text.PlainText
                                text: backend.hostname
                                font.pixelSize: 11
                                font.family: "monospace"
                                color: win.textTertiary
                                elide: Text.ElideRight
                            }
                        }
                    }

                    // Quiet status pill (live circular dot, borderless soft tint)
                    Rectangle {
                        id: modeBadgeRect
                        Layout.fillWidth: true
                        implicitHeight: 30
                        radius: Math.min(4, theme.radius)
                        readonly property color toneCol: win.isPaused
                            ? win.colorDanger
                            : (win.isCapped ? win.colorWarn : win.colorOk)
                        color: Qt.rgba(toneCol.r, toneCol.g, toneCol.b, theme.light ? 0.11 : 0.13)

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 10
                            anchors.rightMargin: 10
                            spacing: 8

                            Rectangle {
                                implicitWidth: 6
                                implicitHeight: 6
                                radius: 3
                                color: modeBadgeRect.toneCol
                            }

                            Label {
                                objectName: "modeBadge"
                                Layout.fillWidth: true
                                textFormat: Text.PlainText
                                elide: Text.ElideRight
                                font.pixelSize: 12
                                font.weight: Font.Medium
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

                    // Navigation items (borderless, crisp typography, subtle shortcut digit)
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 2

                        Repeater {
                            model: win.navItems
                            delegate: Rectangle {
                                id: navRow
                                required property int index
                                required property var modelData
                                readonly property bool selected: win.currentTab === index

                                Layout.fillWidth: true
                                implicitHeight: 36
                                radius: Math.min(4, theme.radius)
                                color: selected
                                    ? Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, theme.light ? 0.12 : 0.14)
                                    : (navMouse.containsMouse ? win.surfaceHover : "transparent")
                                Behavior on color { ColorAnimation { duration: 110 } }

                                Rectangle {
                                    visible: navRow.selected
                                    anchors.left: parent.left
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: 2
                                    height: 16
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
                                        color: navRow.selected ? win.brightFg : win.textBody
                                        elide: Text.ElideRight
                                    }

                                    Label {
                                        textFormat: Text.PlainText
                                        text: navRow.modelData.hint
                                        font.pixelSize: 11
                                        font.family: "monospace"
                                        color: win.textTertiary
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

                    // Clean stacked quick actions
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 6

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
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        implicitHeight: 1
                        color: win.hairlineSubtle
                    }

                    // Quiet daemon footer + shortcuts button
                    RowLayout {
                        Layout.fillWidth: true
                        Layout.leftMargin: 4
                        spacing: 8

                        Rectangle {
                            implicitWidth: 6
                            implicitHeight: 6
                            radius: 3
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

            // =========================================================================
            // RIGHT WORKSPACE STACK + ERROR BANNER
            // =========================================================================
            ColumnLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                spacing: 0

                Rectangle {
                    Layout.fillWidth: true
                    implicitHeight: backend.errorMessage.length > 0 ? 40 : 0
                    visible: backend.errorMessage.length > 0
                    color: Qt.rgba(win.colorDanger.r, win.colorDanger.g, win.colorDanger.b, theme.light ? 0.13 : 0.17)

                    Rectangle {
                        anchors.bottom: parent.bottom
                        anchors.left: parent.left
                        anchors.right: parent.right
                        height: 1
                        color: Qt.rgba(win.colorDanger.r, win.colorDanger.g, win.colorDanger.b, 0.30)
                    }

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 24
                        anchors.rightMargin: 12
                        spacing: 10

                        Label {
                            textFormat: Text.PlainText
                            text: "󰀦"
                            font.pixelSize: 14
                            color: win.colorDanger
                        }

                        Label {
                            Layout.fillWidth: true
                            textFormat: Text.PlainText
                            text: backend.errorMessage
                            font.pixelSize: 12
                            font.weight: Font.Medium
                            color: win.brightFg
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
                        ColumnLayout {
                            anchors.fill: parent
                            spacing: 0

                            // Unified 76px Sticky Header
                            Item {
                                Layout.fillWidth: true
                                implicitHeight: 76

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

                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        spacing: 2

                                        Label {
                                            Layout.fillWidth: true
                                            textFormat: Text.PlainText
                                            text: qsTr("Bridge Overview")
                                            font.pixelSize: 19
                                            font.weight: Font.DemiBold
                                            color: win.brightFg
                                            elide: Text.ElideRight
                                        }

                                        Label {
                                            Layout.fillWidth: true
                                            textFormat: Text.PlainText
                                            text: qsTr("Local LoRa gateway status, active security ceiling, and recent activity.")
                                            font.pixelSize: 12
                                            color: win.textSecondary
                                            elide: Text.ElideRight
                                        }
                                    }

                                    ActionButton {
                                        Layout.alignment: Qt.AlignVCenter
                                        variant: "secondary"
                                        leadingGlyph: "󰖟"
                                        text: qsTr("Test Connections")
                                        onClicked: backend.probeConnectivity()
                                    }

                                    ActionButton {
                                        Layout.alignment: Qt.AlignVCenter
                                        variant: "secondary"
                                        leadingGlyph: "󰑐"
                                        text: qsTr("Refresh")
                                        onClicked: backend.refreshAll()
                                    }
                                }
                            }

                            ScrollView {
                                id: overviewScroll
                                Layout.fillWidth: true
                                Layout.fillHeight: true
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
                                        anchors.topMargin: 22
                                        spacing: 16

                                        // Active Host Mode Strip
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

                                            Rectangle {
                                                Layout.fillWidth: true
                                                implicitHeight: modeFlow.implicitHeight + 8
                                                radius: Math.min(4, theme.radius)
                                                color: win.surfaceTrack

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
                                                        implicitWidth: normRow.implicitWidth + 22
                                                        implicitHeight: 32
                                                        color: active
                                                            ? Qt.rgba(win.colorOk.r, win.colorOk.g, win.colorOk.b, theme.light ? 0.16 : 0.20)
                                                            : (normMouse.containsMouse ? win.surfaceHover : "transparent")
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
                                                                color: normSeg.active ? win.colorOk : win.brightFg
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

                                                    // Paused segment
                                                    Rectangle {
                                                        id: pauseSeg
                                                        readonly property bool active: win.isPaused
                                                        radius: Math.min(4, theme.radius)
                                                        implicitWidth: pauseRow.implicitWidth + 22
                                                        implicitHeight: 32
                                                        color: active
                                                            ? Qt.rgba(win.colorDanger.r, win.colorDanger.g, win.colorDanger.b, theme.light ? 0.15 : 0.20)
                                                            : (pauseMouse.containsMouse ? win.surfaceHover : "transparent")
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
                                                                color: pauseSeg.active ? win.colorDanger : win.brightFg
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
                                                            implicitWidth: capRow.implicitWidth + 22
                                                            implicitHeight: 32
                                                            color: active
                                                                ? Qt.rgba(win.colorWarn.r, win.colorWarn.g, win.colorWarn.b, theme.light ? 0.16 : 0.20)
                                                                : (capMouse.containsMouse ? win.surfaceHover : "transparent")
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
                                                                    color: capSeg.active ? win.colorWarn : win.brightFg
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

                                        // 3 Tight, Baseline-Aligned Telemetry Tiles (108px equal height)
                                        GridLayout {
                                            Layout.fillWidth: true
                                            columns: 3
                                            columnSpacing: 14
                                            rowSpacing: 14

                                            // Tile 1: Bridge Service
                                            Rectangle {
                                                Layout.fillWidth: true
                                                Layout.preferredWidth: 1
                                                implicitHeight: 108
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

                                                    Item { Layout.fillHeight: true }

                                                    RowLayout {
                                                        Layout.fillWidth: true
                                                        spacing: 8

                                                        Label {
                                                            Layout.fillWidth: true
                                                            textFormat: Text.PlainText
                                                            text: backend.daemonActive ? qsTr("Running") : qsTr("Idle")
                                                            font.pixelSize: 20
                                                            font.weight: Font.DemiBold
                                                            color: win.brightFg
                                                            elide: Text.ElideRight
                                                        }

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

                                            // Tile 2: Paired Radios
                                            Rectangle {
                                                Layout.fillWidth: true
                                                Layout.preferredWidth: 1
                                                implicitHeight: 108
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

                                                    Item { Layout.fillHeight: true }

                                                    RowLayout {
                                                        Layout.fillWidth: true
                                                        spacing: 10

                                                        Label {
                                                            textFormat: Text.PlainText
                                                            text: String(backend.devices.length)
                                                            font.pixelSize: 24
                                                            font.weight: Font.Bold
                                                            color: win.brightFg
                                                        }

                                                        Label {
                                                            Layout.fillWidth: true
                                                            Layout.alignment: Qt.AlignBaseline
                                                            horizontalAlignment: Text.AlignRight
                                                            elide: Text.ElideRight
                                                            font.pixelSize: 11
                                                            font.family: "monospace"
                                                            textFormat: Text.PlainText
                                                            color: win.textSecondary
                                                            text: backend.liveRadioText.length > 0 ? backend.liveRadioText : backend.radioUrl
                                                        }
                                                    }
                                                }
                                            }

                                            // Tile 3: Allowlist & Profiles
                                            Rectangle {
                                                Layout.fillWidth: true
                                                Layout.preferredWidth: 1
                                                implicitHeight: 108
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

                                                    Item { Layout.fillHeight: true }

                                                    RowLayout {
                                                        Layout.fillWidth: true
                                                        spacing: 10

                                                        Label {
                                                            textFormat: Text.PlainText
                                                            text: String(backend.tasks.length)
                                                            font.pixelSize: 24
                                                            font.weight: Font.Bold
                                                            color: win.brightFg
                                                        }

                                                        Label {
                                                            Layout.fillWidth: true
                                                            Layout.alignment: Qt.AlignBaseline
                                                            horizontalAlignment: Text.AlignRight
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
                                        }

                                        // Recent Activity (clean borderless hairline rows)
                                        SectionCard {
                                            Layout.fillWidth: true
                                            title: qsTr("Recent Activity")
                                            subtitle: qsTr("Latest authenticated and blocked commands received over LoRa.")
                                            contentSpacing: 4

                                            headerActions: [
                                                ActionButton {
                                                    variant: "secondary"
                                                    compact: true
                                                    text: qsTr("Full Log")
                                                    onClicked: win.currentTab = 4
                                                }
                                            ]

                                            Label {
                                                Layout.fillWidth: true
                                                Layout.topMargin: 6
                                                Layout.bottomMargin: 4
                                                visible: backend.auditEntries.length === 0
                                                textFormat: Text.PlainText
                                                text: qsTr("No LoRa commands recorded yet. Send '?' from a paired radio for a 1-tap numbered menu.")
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
                                                            Layout.preferredWidth: 94
                                                            elide: Text.ElideRight
                                                        }

                                                        Label {
                                                            Layout.fillWidth: true
                                                            textFormat: Text.PlainText
                                                            text: modelData.detail || ""
                                                            font.pixelSize: 12
                                                            color: win.brightFg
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
                    }

                    // =========================================================================
                    // PAGE 1: PROFILES (Master-Detail with Bespoke Inputs & SlimSwitches)
                    // =========================================================================
                    Item {
                        RowLayout {
                            anchors.fill: parent
                            spacing: 0

                            // Left Profile Master Rail
                            Rectangle {
                                Layout.preferredWidth: 232
                                Layout.fillHeight: true
                                color: Qt.tint(win.bg, Qt.rgba(win.fg.r, win.fg.g, win.fg.b, theme.light ? 0.015 : 0.015))

                                Rectangle {
                                    anchors.top: parent.top
                                    anchors.bottom: parent.bottom
                                    anchors.right: parent.right
                                    width: 1
                                    color: win.hairline
                                }

                                ColumnLayout {
                                    anchors.fill: parent
                                    spacing: 0

                                    // Aligned 76px master header
                                    Item {
                                        Layout.fillWidth: true
                                        implicitHeight: 76

                                        Rectangle {
                                            anchors.bottom: parent.bottom
                                            anchors.left: parent.left
                                            anchors.right: parent.right
                                            height: 1
                                            color: win.hairlineSubtle
                                        }

                                        RowLayout {
                                            anchors.fill: parent
                                            anchors.leftMargin: 18
                                            anchors.rightMargin: 14
                                            spacing: 8

                                            Label {
                                                Layout.fillWidth: true
                                                textFormat: Text.PlainText
                                                text: qsTr("Profiles")
                                                font.pixelSize: 16
                                                font.weight: Font.DemiBold
                                                color: win.brightFg
                                            }

                                            ActionButton {
                                                variant: "subtle"
                                                compact: true
                                                leadingGlyph: "+"
                                                text: qsTr("New")
                                                onClicked: newProfileDialog.open()
                                            }
                                        }
                                    }

                                    ListView {
                                        Layout.fillWidth: true
                                        Layout.fillHeight: true
                                        Layout.margins: 10
                                        clip: true
                                        spacing: 3
                                        model: backend.profiles
                                        delegate: Rectangle {
                                            id: profItem
                                            required property int index
                                            required property var modelData
                                            readonly property bool selected: win.selectedProfileIndex === index
                                            readonly property int capCount: (modelData.capabilities || []).length

                                            width: ListView.view.width
                                            height: 56
                                            radius: Math.min(4, theme.radius)
                                            color: selected
                                                ? Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, theme.light ? 0.12 : 0.14)
                                                : (profMouse.containsMouse ? win.surfaceHover : "transparent")
                                            Behavior on color { ColorAnimation { duration: 110 } }

                                            Rectangle {
                                                visible: profItem.selected
                                                anchors.left: parent.left
                                                anchors.verticalCenter: parent.verticalCenter
                                                width: 2
                                                height: 22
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
                                                    color: profItem.selected ? win.brightFg : win.textBody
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

                            // Right Profile Detail Pane
                            ColumnLayout {
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                spacing: 0

                                // Aligned 76px detail header
                                Item {
                                    Layout.fillWidth: true
                                    implicitHeight: 76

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
                                            font.pixelSize: 19
                                            font.weight: Font.DemiBold
                                            color: win.brightFg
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
                                            anchors.topMargin: 22
                                            spacing: 16

                                            // Card 1: Profile Identity
                                            SectionCard {
                                                Layout.fillWidth: true
                                                title: qsTr("Profile Identity")

                                                RowLayout {
                                                    Layout.fillWidth: true
                                                    spacing: 14

                                                    InputField {
                                                        id: profileLabelField
                                                        Layout.fillWidth: true
                                                        Layout.preferredWidth: 1
                                                        label: qsTr("Display Label")
                                                        placeholderText: qsTr("e.g. Home Admin")
                                                        text: win.editProfileLabel
                                                        onTextEdited: function(t) { win.editProfileLabel = t }
                                                    }

                                                    InputField {
                                                        id: profileDescField
                                                        Layout.fillWidth: true
                                                        Layout.preferredWidth: 2
                                                        label: qsTr("Description")
                                                        placeholderText: qsTr("Short summary of what this profile allows")
                                                        text: win.editProfileDesc
                                                        onTextEdited: function(t) { win.editProfileDesc = t }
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

                                            // Card 3: Allowed Commands & Apps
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
                                                                : win.surfaceTrack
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
                                                                    color: taskChip.picked ? theme.accent : win.brightFg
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

                                            // Card 4: MODC Server Skills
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
                                                    Layout.topMargin: 10
                                                    Layout.bottomMargin: 10
                                                    implicitHeight: 1
                                                    color: win.hairlineSubtle
                                                }

                                                RowLayout {
                                                    Layout.fillWidth: true
                                                    spacing: 14

                                                    InputField {
                                                        Layout.fillWidth: true
                                                        label: qsTr("Allowed MODC Apps")
                                                        placeholderText: qsTr("* or comma-separated IDs")
                                                        text: win.editModcApps
                                                        onTextEdited: function(t) { win.editModcApps = t }
                                                    }

                                                    InputField {
                                                        Layout.fillWidth: true
                                                        label: qsTr("Allowed MODC VMs")
                                                        placeholderText: qsTr("* or comma-separated IDs")
                                                        text: win.editModcVms
                                                        onTextEdited: function(t) { win.editModcVms = t }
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
                    // PAGE 2: COMMANDS & APPS (Unified Single-Surface Workspace, Zero Staggered Buttons)
                    // =========================================================================
                    Item {
                        ColumnLayout {
                            anchors.fill: parent
                            spacing: 0

                            // Unified 76px Sticky Header
                            Item {
                                Layout.fillWidth: true
                                implicitHeight: 76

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

                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        spacing: 2

                                        Label {
                                            Layout.fillWidth: true
                                            textFormat: Text.PlainText
                                            text: qsTr("Commands & Apps")
                                            font.pixelSize: 19
                                            font.weight: Font.DemiBold
                                            color: win.brightFg
                                            elide: Text.ElideRight
                                        }

                                        Label {
                                            Layout.fillWidth: true
                                            textFormat: Text.PlainText
                                            text: qsTr("Send '?' on LoRa for a numbered menu, reply with a slot (#2, #3…), or type the name directly.")
                                            font.pixelSize: 12
                                            color: win.textSecondary
                                            elide: Text.ElideRight
                                        }
                                    }

                                    ActionButton {
                                        Layout.alignment: Qt.AlignVCenter
                                        visible: win.commandsSubTab === 1
                                        variant: "secondary"
                                        leadingGlyph: "󰑐"
                                        text: qsTr("Rescan")
                                        onClicked: backend.loadDesktopApps()
                                    }

                                    ActionButton {
                                        Layout.alignment: Qt.AlignVCenter
                                        variant: "primary"
                                        leadingGlyph: "+"
                                        text: qsTr("Custom Command")
                                        onClicked: newCmdDialog.open()
                                    }
                                }
                            }

                            // Unified Content Body (Segmented Switcher + Inline Search + Single Clean Table)
                            ColumnLayout {
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                Layout.leftMargin: 28
                                Layout.rightMargin: 28
                                Layout.topMargin: 18
                                Layout.bottomMargin: 24
                                spacing: 14

                                // Aligned 36px Toolbar Row: Segmented Control (left) + Search Input (right)
                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 14

                                    Rectangle {
                                        Layout.alignment: Qt.AlignVCenter
                                        implicitWidth: segRow.implicitWidth + 6
                                        implicitHeight: 36
                                        radius: Math.min(4, theme.radius)
                                        color: win.surfaceTrack

                                        RowLayout {
                                            id: segRow
                                            anchors.centerIn: parent
                                            spacing: 3

                                            Rectangle {
                                                id: allowedTabRect
                                                readonly property bool active: win.commandsSubTab === 0
                                                implicitWidth: allowedTabRow.implicitWidth + 22
                                                implicitHeight: 30
                                                radius: Math.min(4, theme.radius)
                                                color: active
                                                    ? win.surfaceCard
                                                    : (allowedTabMouse.containsMouse ? win.surfaceHover : "transparent")
                                                Behavior on color { ColorAnimation { duration: 110 } }

                                                RowLayout {
                                                    id: allowedTabRow
                                                    anchors.centerIn: parent
                                                    spacing: 7
                                                    Label {
                                                        textFormat: Text.PlainText
                                                        text: qsTr("Allowed on LoRa")
                                                        font.pixelSize: 12
                                                        font.weight: allowedTabRect.active ? Font.DemiBold : Font.Medium
                                                        color: allowedTabRect.active ? win.brightFg : win.textSecondary
                                                    }
                                                    StatusPill {
                                                        text: String(backend.tasks.length)
                                                        tone: allowedTabRect.active ? "accent" : "neutral"
                                                    }
                                                }

                                                MouseArea {
                                                    id: allowedTabMouse
                                                    anchors.fill: parent
                                                    hoverEnabled: true
                                                    cursorShape: Qt.PointingHandCursor
                                                    onClicked: win.commandsSubTab = 0
                                                }
                                            }

                                            Rectangle {
                                                id: catalogTabRect
                                                readonly property bool active: win.commandsSubTab === 1
                                                implicitWidth: catalogTabRow.implicitWidth + 22
                                                implicitHeight: 30
                                                radius: Math.min(4, theme.radius)
                                                color: active
                                                    ? win.surfaceCard
                                                    : (catalogTabMouse.containsMouse ? win.surfaceHover : "transparent")
                                                Behavior on color { ColorAnimation { duration: 110 } }

                                                RowLayout {
                                                    id: catalogTabRow
                                                    anchors.centerIn: parent
                                                    spacing: 7
                                                    Label {
                                                        textFormat: Text.PlainText
                                                        text: qsTr("App Catalog")
                                                        font.pixelSize: 12
                                                        font.weight: catalogTabRect.active ? Font.DemiBold : Font.Medium
                                                        color: catalogTabRect.active ? win.brightFg : win.textSecondary
                                                    }
                                                    StatusPill {
                                                        text: String(backend.desktopApps.length)
                                                        tone: catalogTabRect.active ? "accent" : "neutral"
                                                    }
                                                }

                                                MouseArea {
                                                    id: catalogTabMouse
                                                    anchors.fill: parent
                                                    hoverEnabled: true
                                                    cursorShape: Qt.PointingHandCursor
                                                    onClicked: {
                                                        win.commandsSubTab = 1
                                                        if (backend.desktopApps.length === 0) backend.loadDesktopApps()
                                                    }
                                                }
                                            }
                                        }
                                    }

                                    Item { Layout.fillWidth: true }

                                    InputField {
                                        Layout.alignment: Qt.AlignVCenter
                                        Layout.preferredWidth: 280
                                        leadingGlyph: "󰍉"
                                        clearable: true
                                        placeholderText: qsTr("Filter commands & apps...")
                                        text: win.commandsFilter
                                        onTextEdited: function(t) { win.commandsFilter = t }
                                    }
                                }

                                // Single Calm Elevated List Surface (NO box-inside-box borders!)
                                Rectangle {
                                    Layout.fillWidth: true
                                    Layout.fillHeight: true
                                    radius: theme.radius
                                    color: win.surfaceCard
                                    border.width: 1
                                    border.color: win.hairline
                                    clip: true

                                    // SUBTAB 0: ALLOWED ON LORA
                                    ListView {
                                        anchors.fill: parent
                                        visible: win.commandsSubTab === 0
                                        clip: true
                                        model: win.filteredAllowedTasks()
                                        delegate: Rectangle {
                                            id: allowedRow
                                            required property int index
                                            required property var modelData
                                            readonly property bool isApp: modelData.kind === "desktop-app"

                                            width: ListView.view.width
                                            height: 58
                                            color: allowedHover.hovered ? win.surfaceHover : "transparent"
                                            Behavior on color { ColorAnimation { duration: 90 } }

                                            HoverHandler { id: allowedHover }

                                            Rectangle {
                                                visible: allowedRow.index > 0
                                                anchors.top: parent.top
                                                anchors.left: parent.left
                                                anchors.right: parent.right
                                                anchors.leftMargin: 18
                                                anchors.rightMargin: 18
                                                height: 1
                                                color: win.hairlineSubtle
                                            }

                                            RowLayout {
                                                anchors.fill: parent
                                                anchors.leftMargin: 18
                                                anchors.rightMargin: 18
                                                spacing: 14

                                                // Circular soft emblem
                                                Rectangle {
                                                    Layout.alignment: Qt.AlignVCenter
                                                    implicitWidth: 32
                                                    implicitHeight: 32
                                                    radius: 16
                                                    color: allowedRow.isApp
                                                        ? Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, theme.light ? 0.13 : 0.16)
                                                        : Qt.rgba(win.fg.r, win.fg.g, win.fg.b, theme.light ? 0.07 : 0.085)

                                                    Label {
                                                        anchors.centerIn: parent
                                                        textFormat: Text.PlainText
                                                        text: allowedRow.isApp ? "󰀻" : "󰆍"
                                                        font.pixelSize: 14
                                                        color: allowedRow.isApp ? theme.accent : win.textSecondary
                                                    }
                                                }

                                                ColumnLayout {
                                                    Layout.fillWidth: true
                                                    Layout.minimumWidth: 0
                                                    Layout.alignment: Qt.AlignVCenter
                                                    spacing: 2

                                                    Label {
                                                        Layout.fillWidth: true
                                                        textFormat: Text.PlainText
                                                        text: allowedRow.modelData.name
                                                        font.pixelSize: 13
                                                        font.weight: Font.DemiBold
                                                        color: win.brightFg
                                                        elide: Text.ElideRight
                                                    }

                                                    Label {
                                                        Layout.fillWidth: true
                                                        textFormat: Text.PlainText
                                                        text: allowedRow.modelData.execDisplay || allowedRow.modelData.description
                                                        font.pixelSize: 11
                                                        font.family: "monospace"
                                                        color: win.textSecondary
                                                        elide: Text.ElideRight
                                                    }
                                                }

                                                StatusPill {
                                                    Layout.alignment: Qt.AlignVCenter
                                                    visible: win.taskSpeedDialSlot(allowedRow.modelData.name) > 0
                                                    text: "#" + win.taskSpeedDialSlot(allowedRow.modelData.name)
                                                    tone: "neutral"
                                                    monospace: true
                                                }

                                                StatusPill {
                                                    Layout.alignment: Qt.AlignVCenter
                                                    text: allowedRow.isApp ? qsTr("App") : qsTr("Cmd")
                                                    tone: allowedRow.isApp ? "accent" : "neutral"
                                                }

                                                StatusPill {
                                                    Layout.alignment: Qt.AlignVCenter
                                                    text: allowedRow.modelData.tier === "read" ? qsTr("Read") : qsTr("Write")
                                                    tone: allowedRow.modelData.tier === "read" ? "ok" : "warn"
                                                }

                                                ActionButton {
                                                    Layout.alignment: Qt.AlignVCenter
                                                    Layout.preferredWidth: 84
                                                    variant: "danger"
                                                    compact: true
                                                    text: qsTr("Remove")
                                                    onClicked: backend.removeTask(allowedRow.modelData.name)
                                                }
                                            }
                                        }
                                    }

                                    EmptyState {
                                        anchors.centerIn: parent
                                        width: parent.width - 40
                                        visible: win.commandsSubTab === 0 && backend.tasks.length === 0
                                        glyph: "󰆍"
                                        title: qsTr("No allowed commands yet")
                                        subtitle: qsTr("Browse your installed applications or add a custom shell-free command to invoke over LoRa.")
                                        actionText: qsTr("Browse App Catalog")
                                        onActionClicked: {
                                            win.commandsSubTab = 1
                                            if (backend.desktopApps.length === 0) backend.loadDesktopApps()
                                        }
                                    }

                                    // SUBTAB 1: INSTALLED APP CATALOG (Identical 58px rows & uniform 84px right column!)
                                    ListView {
                                        anchors.fill: parent
                                        visible: win.commandsSubTab === 1
                                        clip: true
                                        model: win.filteredDesktopApps()
                                        delegate: Rectangle {
                                            id: appRow
                                            required property int index
                                            required property var modelData
                                            readonly property string existingTaskName: win.findAllowedTaskByDesktopId(modelData.desktopId)
                                            readonly property bool alreadyAllowed: existingTaskName.length > 0
                                            readonly property string initialLetter: (modelData.name && modelData.name.length > 0)
                                                ? modelData.name.slice(0, 1).toUpperCase()
                                                : "A"

                                            width: ListView.view.width
                                            height: 58
                                            color: appHover.hovered ? win.surfaceHover : "transparent"
                                            Behavior on color { ColorAnimation { duration: 90 } }

                                            HoverHandler { id: appHover }

                                            Rectangle {
                                                visible: appRow.index > 0
                                                anchors.top: parent.top
                                                anchors.left: parent.left
                                                anchors.right: parent.right
                                                anchors.leftMargin: 18
                                                anchors.rightMargin: 18
                                                height: 1
                                                color: win.hairlineSubtle
                                            }

                                            RowLayout {
                                                anchors.fill: parent
                                                anchors.leftMargin: 18
                                                anchors.rightMargin: 18
                                                spacing: 14

                                                Rectangle {
                                                    Layout.alignment: Qt.AlignVCenter
                                                    implicitWidth: 32
                                                    implicitHeight: 32
                                                    radius: 16
                                                    color: appRow.alreadyAllowed
                                                        ? Qt.rgba(win.colorOk.r, win.colorOk.g, win.colorOk.b, theme.light ? 0.13 : 0.16)
                                                        : Qt.rgba(win.fg.r, win.fg.g, win.fg.b, theme.light ? 0.07 : 0.085)

                                                    Label {
                                                        anchors.centerIn: parent
                                                        textFormat: Text.PlainText
                                                        text: appRow.initialLetter
                                                        font.pixelSize: 13
                                                        font.weight: Font.DemiBold
                                                        color: appRow.alreadyAllowed ? win.colorOk : win.brightFg
                                                    }
                                                }

                                                ColumnLayout {
                                                    Layout.fillWidth: true
                                                    Layout.minimumWidth: 0
                                                    Layout.alignment: Qt.AlignVCenter
                                                    spacing: 2

                                                    Label {
                                                        Layout.fillWidth: true
                                                        textFormat: Text.PlainText
                                                        text: appRow.modelData.name
                                                        font.pixelSize: 13
                                                        font.weight: Font.Medium
                                                        color: win.brightFg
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
                                                    Layout.alignment: Qt.AlignVCenter
                                                    visible: appRow.alreadyAllowed
                                                    text: qsTr("Allowed")
                                                    tone: "ok"
                                                    showDot: true
                                                }

                                                ActionButton {
                                                    Layout.alignment: Qt.AlignVCenter
                                                    Layout.preferredWidth: 84
                                                    variant: appRow.alreadyAllowed ? "danger" : "subtle"
                                                    compact: true
                                                    text: appRow.alreadyAllowed ? qsTr("Remove") : qsTr("Allow")
                                                    onClicked: {
                                                        if (appRow.alreadyAllowed) {
                                                            backend.removeTask(appRow.existingTaskName)
                                                        } else {
                                                            backend.addDesktopAppTask(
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
                    // PAGE 3: PAIRED DEVICES (Unified 34px Controls on One Centerline)
                    // =========================================================================
                    Item {
                        ColumnLayout {
                            anchors.fill: parent
                            spacing: 0

                            // Unified 76px Sticky Header
                            Item {
                                Layout.fillWidth: true
                                implicitHeight: 76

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

                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        spacing: 2

                                        RowLayout {
                                            spacing: 8
                                            Label {
                                                textFormat: Text.PlainText
                                                text: qsTr("Paired LoRa Devices")
                                                font.pixelSize: 19
                                                font.weight: Font.DemiBold
                                                color: win.brightFg
                                            }
                                            StatusPill {
                                                text: String(backend.devices.length)
                                                tone: backend.devices.length > 0 ? "accent" : "neutral"
                                            }
                                        }

                                        Label {
                                            Layout.fillWidth: true
                                            textFormat: Text.PlainText
                                            text: qsTr("Trusted radios pinned by Meshtastic node ID with per-device auth policy.")
                                            font.pixelSize: 12
                                            color: win.textSecondary
                                            elide: Text.ElideRight
                                        }
                                    }

                                    ActionButton {
                                        Layout.alignment: Qt.AlignVCenter
                                        visible: backend.devices.length > 0
                                        variant: "primary"
                                        leadingGlyph: "󰐻"
                                        text: qsTr("Pair New Radio")
                                        onClicked: pairDialog.open()
                                    }
                                }
                            }

                            Item {
                                Layout.fillWidth: true
                                Layout.fillHeight: true

                                Rectangle {
                                    anchors.fill: parent
                                    anchors.leftMargin: 28
                                    anchors.rightMargin: 28
                                    anchors.topMargin: 22
                                    anchors.bottomMargin: 24
                                    visible: backend.devices.length > 0
                                    radius: theme.radius
                                    color: win.surfaceCard
                                    border.width: 1
                                    border.color: win.hairline
                                    clip: true

                                    ListView {
                                        anchors.fill: parent
                                        clip: true
                                        model: backend.devices
                                        delegate: Rectangle {
                                            id: devRow
                                            required property int index
                                            required property var modelData

                                            width: ListView.view.width
                                            height: 74
                                            color: devHover.hovered ? win.surfaceHover : "transparent"
                                            Behavior on color { ColorAnimation { duration: 90 } }

                                            HoverHandler { id: devHover }

                                            Rectangle {
                                                visible: devRow.index > 0
                                                anchors.top: parent.top
                                                anchors.left: parent.left
                                                anchors.right: parent.right
                                                anchors.leftMargin: 20
                                                anchors.rightMargin: 20
                                                height: 1
                                                color: win.hairlineSubtle
                                            }

                                            RowLayout {
                                                anchors.fill: parent
                                                anchors.leftMargin: 20
                                                anchors.rightMargin: 20
                                                spacing: 14

                                                Rectangle {
                                                    Layout.alignment: Qt.AlignVCenter
                                                    implicitWidth: 38
                                                    implicitHeight: 38
                                                    radius: 19
                                                    color: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, theme.light ? 0.13 : 0.16)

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
                                                    Layout.minimumWidth: 0
                                                    Layout.alignment: Qt.AlignVCenter
                                                    spacing: 5

                                                    RowLayout {
                                                        Layout.fillWidth: true
                                                        spacing: 8

                                                        Label {
                                                            textFormat: Text.PlainText
                                                            text: devRow.modelData.label || devRow.modelData.nodeIdHex
                                                            font.pixelSize: 14
                                                            font.weight: Font.DemiBold
                                                            color: win.brightFg
                                                            elide: Text.ElideRight
                                                        }

                                                        StatusPill {
                                                            text: devRow.modelData.nodeIdHex
                                                            tone: "neutral"
                                                            monospace: true
                                                        }

                                                        Item { Layout.fillWidth: true }
                                                    }

                                                    RowLayout {
                                                        spacing: 6

                                                        StatusPill {
                                                            visible: Boolean(devRow.modelData.requirePki)
                                                            text: devRow.modelData.authMode === "pki-trusted" ? qsTr("PKI Trusted") : "PKI"
                                                            tone: devRow.modelData.authMode === "pki-trusted" ? "ok" : "accent"
                                                            showDot: devRow.modelData.authMode === "pki-trusted"
                                                        }

                                                        StatusPill {
                                                            text: devRow.modelData.hasPerDeviceTotp ? qsTr("Per-device TOTP") : qsTr("Global TOTP")
                                                            tone: "neutral"
                                                        }
                                                    }
                                                }

                                                SelectBox {
                                                    Layout.alignment: Qt.AlignVCenter
                                                    Layout.preferredWidth: 158
                                                    model: win.authModeOptions
                                                    textRole: "label"
                                                    currentIndex: win.authModeIndex(devRow.modelData.authMode)
                                                    onActivated: function(idx) {
                                                        backend.setDeviceAuthMode(devRow.modelData.nodeIdHex, win.authModeOptions[idx].id)
                                                    }
                                                }

                                                SelectBox {
                                                    Layout.alignment: Qt.AlignVCenter
                                                    Layout.preferredWidth: 152
                                                    model: backend.profiles.map(function(p) { return p.id })
                                                    currentIndex: Math.max(0, model.indexOf(devRow.modelData.profile))
                                                    onActivated: function(idx) {
                                                        backend.assignDeviceProfile(devRow.modelData.nodeIdHex, model[idx])
                                                    }
                                                }

                                                ActionButton {
                                                    Layout.alignment: Qt.AlignVCenter
                                                    variant: "danger"
                                                    text: qsTr("Revoke")
                                                    onClicked: backend.revokeDevice(devRow.modelData.nodeIdHex)
                                                }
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
                    // PAGE 4: CONNECTIONS & SETTINGS (Bespoke 36px Inputs + SlimSwitches)
                    // =========================================================================
                    Item {
                        ColumnLayout {
                            anchors.fill: parent
                            spacing: 0

                            // Unified 76px Sticky Header
                            Item {
                                Layout.fillWidth: true
                                implicitHeight: 76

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

                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        spacing: 2

                                        Label {
                                            Layout.fillWidth: true
                                            textFormat: Text.PlainText
                                            text: qsTr("Connections & Settings")
                                            font.pixelSize: 19
                                            font.weight: Font.DemiBold
                                            color: win.brightFg
                                            elide: Text.ElideRight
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
                                        Layout.alignment: Qt.AlignVCenter
                                        visible: backend.pinConfigured
                                        variant: "danger"
                                        text: qsTr("Clear Fallback PIN")
                                        onClicked: win.commitSettings(true)
                                    }

                                    ActionButton {
                                        Layout.alignment: Qt.AlignVCenter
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
                                        anchors.topMargin: 22
                                        spacing: 16

                                        // Section 1: Radio & Authentication
                                        SectionCard {
                                            Layout.fillWidth: true
                                            title: qsTr("Off-Grid OS Radio & Authentication")
                                            subtitle: qsTr("Connection to your local Off-Grid OS gateway radio and LoRa command verification rules.")
                                            contentSpacing: 14

                                            GridLayout {
                                                Layout.fillWidth: true
                                                columns: 2
                                                columnSpacing: 16
                                                rowSpacing: 14

                                                InputField {
                                                    id: radioUrlField
                                                    Layout.columnSpan: 2
                                                    Layout.fillWidth: true
                                                    monospace: true
                                                    label: qsTr("Home Off-Grid OS Radio URL")
                                                    placeholderText: "http://192.168.1.154"
                                                }

                                                InputField {
                                                    id: pollField
                                                    Layout.fillWidth: true
                                                    monospace: true
                                                    label: qsTr("Poll Interval (ms)")
                                                    placeholderText: "1500"
                                                }

                                                InputField {
                                                    id: sessionTimeoutField
                                                    Layout.fillWidth: true
                                                    monospace: true
                                                    label: qsTr("Timed Session Timeout (min)")
                                                    placeholderText: "30"
                                                }

                                                InputField {
                                                    id: pinField
                                                    Layout.columnSpan: 2
                                                    Layout.fillWidth: true
                                                    echoMode: TextInput.Password
                                                    label: qsTr("Fallback Challenge PIN")
                                                    placeholderText: qsTr("Leave blank to keep existing PIN")
                                                }
                                            }

                                            ColumnLayout {
                                                Layout.fillWidth: true
                                                spacing: 0

                                                ToggleRow {
                                                    Layout.fillWidth: true
                                                    showDivider: true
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
                                            contentSpacing: 12

                                            ToggleRow {
                                                Layout.fillWidth: true
                                                title: qsTr("Enable MODC Server Integration")
                                                subtitle: qsTr("Turn off when running standalone on an Omarchy desktop without MODC.")
                                                checked: win.setModcEnabled
                                                onToggled: function(v) { win.setModcEnabled = v }
                                            }

                                            RowLayout {
                                                Layout.fillWidth: true
                                                visible: win.setModcEnabled
                                                spacing: 16

                                                InputField {
                                                    id: modcUrlField
                                                    Layout.fillWidth: true
                                                    monospace: true
                                                    label: qsTr("Local MODC omarchyd URL")
                                                    placeholderText: "http://127.0.0.1:2021"
                                                }

                                                InputField {
                                                    id: tokenField
                                                    Layout.fillWidth: true
                                                    echoMode: TextInput.Password
                                                    label: qsTr("MODC Device Token")
                                                    placeholderText: qsTr("Leave blank to keep existing token")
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
                                                Layout.bottomMargin: 4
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
                                                            Layout.preferredWidth: 94
                                                            color: win.textSecondary
                                                            elide: Text.ElideRight
                                                        }

                                                        Label {
                                                            Layout.fillWidth: true
                                                            textFormat: Text.PlainText
                                                            font.pixelSize: 12
                                                            text: modelData.detail || ""
                                                            color: win.brightFg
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

        Overlay.modal: Rectangle { color: win.modalScrim }

        background: Rectangle {
            color: win.surfaceCard
            border.width: 1
            border.color: win.hairline
            radius: theme.radius
        }

        onOpened: {
            newProfId.text = ""
            newProfLabel.text = ""
            newProfId.forceInputFocus()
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
                    font.pixelSize: 16
                    font.weight: Font.DemiBold
                    color: win.brightFg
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

            InputField {
                id: newProfId
                Layout.fillWidth: true
                monospace: true
                label: qsTr("Profile ID")
                placeholderText: qsTr("e.g. media-remote")
            }

            InputField {
                id: newProfLabel
                Layout.fillWidth: true
                label: qsTr("Display Label")
                placeholderText: qsTr("e.g. Media Remote")
            }

            Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: win.hairlineSubtle }

            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                Item { Layout.fillWidth: true }

                ActionButton {
                    variant: "secondary"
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

        Overlay.modal: Rectangle { color: win.modalScrim }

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
            cmdNameField.forceInputFocus()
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
                    font.pixelSize: 16
                    font.weight: Font.DemiBold
                    color: win.brightFg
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

            InputField {
                id: cmdNameField
                Layout.fillWidth: true
                monospace: true
                label: qsTr("LoRa Task Name")
                placeholderText: qsTr("e.g. restart-waybar")
            }

            InputField {
                id: cmdDescField
                Layout.fillWidth: true
                label: qsTr("Short Description")
                placeholderText: qsTr("e.g. Reload top bar")
            }

            InputField {
                id: cmdArgvField
                Layout.fillWidth: true
                monospace: true
                label: qsTr("Executable & Arguments")
                placeholderText: qsTr("e.g. uptime -p")
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 12
                Label {
                    Layout.preferredWidth: 112
                    textFormat: Text.PlainText
                    text: qsTr("Permission Tier")
                    font.pixelSize: 12
                    font.weight: Font.Medium
                    color: win.textSecondary
                }
                SelectBox {
                    id: cmdTierCombo
                    Layout.fillWidth: true
                    model: ["write", "read"]
                }
            }

            Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: win.hairlineSubtle }

            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                Item { Layout.fillWidth: true }

                ActionButton {
                    variant: "secondary"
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

        Overlay.modal: Rectangle { color: win.modalScrim }

        background: Rectangle {
            color: win.surfaceCard
            border.width: 1
            border.color: win.hairline
            radius: theme.radius
        }

        ColumnLayout {
            implicitWidth: 460
            spacing: 16
            LayoutMirroring.enabled: win.rightToLeft
            LayoutMirroring.childrenInherit: true

            RowLayout {
                Layout.fillWidth: true
                spacing: 12

                Rectangle {
                    implicitWidth: 36
                    implicitHeight: 36
                    radius: 18
                    color: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, theme.light ? 0.13 : 0.16)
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
                    spacing: 2
                    Label {
                        Layout.fillWidth: true
                        textFormat: Text.PlainText
                        text: qsTr("Pair Field Radio")
                        font.pixelSize: 16
                        font.weight: Font.DemiBold
                        color: win.brightFg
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
                            implicitHeight: 2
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

            // STAGE 1: Setup
            ColumnLayout {
                Layout.fillWidth: true
                visible: backend.pairingStage === "idle" || backend.pairingStage === "error"
                spacing: 12

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 12
                    Label {
                        Layout.preferredWidth: 102
                        textFormat: Text.PlainText
                        text: qsTr("Assign Profile")
                        font.pixelSize: 12
                        font.weight: Font.Medium
                        color: win.textSecondary
                    }
                    SelectBox {
                        id: pairProfileCombo
                        Layout.fillWidth: true
                        model: backend.profiles.map(function(p) { return p.id })
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 12
                    Label {
                        Layout.preferredWidth: 102
                        textFormat: Text.PlainText
                        text: qsTr("Auth Mode")
                        font.pixelSize: 12
                        font.weight: Font.Medium
                        color: win.textSecondary
                    }
                    SelectBox {
                        id: pairAuthCombo
                        Layout.fillWidth: true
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
                    interactive: win.pairAuthMode !== "pki-trusted"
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
                    implicitHeight: 64
                    radius: Math.min(4, theme.radius)
                    color: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, theme.light ? 0.10 : 0.13)

                    Label {
                        anchors.centerIn: parent
                        textFormat: Text.PlainText
                        text: backend.pairingCode.length > 0 ? ("PAIR " + backend.pairingCode) : qsTr("Opening window...")
                        font.pixelSize: 22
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

            // STAGE 3: Matched incoming DM — verify signal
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
                    color: win.brightFg
                }

                Rectangle {
                    Layout.fillWidth: true
                    implicitHeight: candCol.implicitHeight + 20
                    radius: Math.min(4, theme.radius)
                    color: win.surfaceTrack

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
                                color: win.brightFg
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

                InputField {
                    id: pairLabelField
                    Layout.fillWidth: true
                    label: qsTr("Device Label")
                    placeholderText: qsTr("e.g. My T-Deck Plus")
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

                InputField {
                    Layout.fillWidth: true
                    readOnly: true
                    monospace: true
                    text: backend.pairedTotpSecret
                }
            }

            Rectangle {
                Layout.fillWidth: true
                visible: backend.pairingStage === "error" && backend.pairingMessage.length > 0
                implicitHeight: pairErrLbl.implicitHeight + 16
                radius: Math.min(4, theme.radius)
                color: Qt.rgba(win.colorDanger.r, win.colorDanger.g, win.colorDanger.b, 0.14)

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

        Overlay.modal: Rectangle { color: win.modalScrim }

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
                    color: win.brightFg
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
                            color: win.brightFg
                        }

                        Rectangle {
                            implicitWidth: Math.max(52, keyLbl.implicitWidth + 14)
                            implicitHeight: 24
                            radius: Math.min(4, theme.radius)
                            color: win.surfaceTrack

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
