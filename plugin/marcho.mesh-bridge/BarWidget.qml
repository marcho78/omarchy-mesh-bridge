import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui

BarWidget {
  id: root
  moduleName: "marcho.mesh-bridge"
  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  property bool popupOpen: false
  property bool daemonActive: false
  property string hostMode: "normal"
  property int peerCount: 0
  property int taskCount: 0
  property var profileList: []
  property var recentEvents: []
  property string lastError: ""

  readonly property string homeDir: Quickshell.env("HOME") || ""
  readonly property string cliBin: homeDir.length > 0 ? (homeDir + "/.local/bin/omarchy-mesh-bridge") : "omarchy-mesh-bridge"
  readonly property string guiBin: homeDir.length > 0 ? (homeDir + "/.local/bin/mesh-bridge") : "mesh-bridge"
  readonly property bool isPaused: hostMode === "paused"
  readonly property bool isCapped: hostMode.indexOf("profile:") === 0

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  function plain(raw) {
    return String(raw || "").replace(/[<>]/g, "").replace(/\s+/g, " ").trim().slice(0, 120)
  }

  function close() {
    popupOpen = false
  }

  function barGlyph() {
    if (isPaused) return "󱔑"
    if (isCapped) return "󰀂"
    return "󰐻"
  }

  function buildTooltip() {
    var radiosText = strings.tn("radios", peerCount).arg(Commons.I18n.formatNumber(peerCount))
    if (isPaused) return plain(strings.t("tooltip.paused").arg(radiosText))
    if (isCapped) return plain(strings.t("tooltip.profile").arg(hostMode.slice(8)).arg(radiosText))
    return plain(strings.t("tooltip.normal").arg(radiosText))
  }

  function refreshAll() {
    if (!statusProc.running) {
      statusProc.command = [cliBin, "status", "--json"]
      statusProc.running = true
    }
    if (popupOpen && !auditProc.running) {
      auditProc.command = [cliBin, "audit", "--limit", "4", "--json"]
      auditProc.running = true
    }
  }

  function switchMode(targetMode) {
    if (modeProc.running) return
    modeProc.command = [cliBin, "mode", targetMode, "--json"]
    modeProc.running = true
  }

  function togglePause() {
    switchMode(isPaused ? "normal" : "paused")
  }

  function launchGui(pairMode) {
    popupOpen = false
    if (!root.bar) return
    root.bar.run(pairMode ? (guiBin + " --pair") : guiBin)
  }

  function restartDaemon() {
    if (daemonProc.running) return
    daemonProc.command = ["systemctl", "--user", daemonActive ? "restart" : "start", "omarchy-mesh-bridge.service"]
    daemonProc.running = true
  }

  Component.onCompleted: refreshAll()
  onPopupOpenChanged: {
    if (popupOpen) refreshAll()
  }

  Process {
    id: statusProc
    running: false
    command: []
    stdout: StdioCollector { id: statusOut; waitForEnd: true }
    stderr: StdioCollector { id: statusErr; waitForEnd: true }
    onExited: function(code) {
      if (code !== 0) {
        root.lastError = root.plain(statusErr.text)
        return
      }
      try {
        var obj = JSON.parse(String(statusOut.text || "{}"))
        root.daemonActive = Boolean(obj.daemonActive)
        root.hostMode = root.plain(obj.hostMode || "normal")
        root.peerCount = Math.max(0, Number(obj.peerCount || 0))
        root.taskCount = Math.max(0, Number(obj.taskCount || 0))
        root.profileList = Array.isArray(obj.profiles) ? obj.profiles.slice(0, 8) : []
        root.lastError = ""
      } catch (e) {
        root.lastError = "invalid status json"
      }
    }
  }

  Process {
    id: auditProc
    running: false
    command: []
    stdout: StdioCollector { id: auditOut; waitForEnd: true }
    onExited: function(code) {
      if (code !== 0) return
      try {
        var obj = JSON.parse(String(auditOut.text || "{}"))
        root.recentEvents = Array.isArray(obj.entries) ? obj.entries.slice(0, 4) : []
      } catch (e) {}
    }
  }

  Process {
    id: modeProc
    running: false
    command: []
    stderr: StdioCollector { id: modeErr; waitForEnd: true }
    onExited: function(code) {
      if (code !== 0) root.lastError = root.plain(modeErr.text)
      root.refreshAll()
    }
  }

  Process {
    id: daemonProc
    running: false
    command: []
    onExited: root.refreshAll()
  }

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: root.barGlyph()
    active: root.isPaused || root.isCapped
    tooltipText: root.buildTooltip()
    onPressed: function(mouseButton) {
      if (mouseButton === Qt.RightButton) {
        root.togglePause()
      } else if (mouseButton === Qt.MiddleButton) {
        root.launchGui(false)
      } else {
        root.popupOpen = !root.popupOpen
      }
    }
  }

  PopupCard {
    id: popup
    anchorItem: root
    bar: root.bar
    owner: root
    open: root.popupOpen
    contentWidth: popup.fittedContentWidth(Style.space(310))
    contentHeight: popup.fittedContentHeight(cardColumn.implicitHeight)

    Column {
      id: cardColumn
      width: parent.width
      spacing: Style.space(10)

      // Header row
      Row {
        width: parent.width
        spacing: Style.space(8)

        Text {
          textFormat: Text.PlainText
          text: strings.t("title")
          color: Commons.Color.popups.text
          font.family: Style.font.family
          font.pixelSize: Style.font.subtitle
          font.bold: true
        }

        Item { width: Style.space(4); height: 1 }

        Rectangle {
          radius: Style.space(4)
          color: root.daemonActive ? Commons.Color.accent : Commons.Color.menu.selectedBackground
          implicitWidth: statusBadge.implicitWidth + Style.space(10)
          implicitHeight: statusBadge.implicitHeight + Style.space(4)
          anchors.verticalCenter: parent.verticalCenter

          Text {
            id: statusBadge
            anchors.centerIn: parent
            textFormat: Text.PlainText
            text: root.daemonActive ? strings.t("status.active") : strings.t("status.stopped")
            color: root.daemonActive ? Commons.Color.popups.background : Commons.Color.popups.text
            font.family: Style.font.family
            font.pixelSize: Style.font.caption
            font.bold: true
          }
        }
      }

      Text {
        width: parent.width
        textFormat: Text.PlainText
        text: strings.tn("radios", root.peerCount).arg(Commons.I18n.formatNumber(root.peerCount))
          + "  ·  "
          + strings.tn("tasks", root.taskCount).arg(Commons.I18n.formatNumber(root.taskCount))
        color: Commons.Color.muted
        font.family: Style.font.family
        font.pixelSize: Style.font.caption
      }

      // Host Mode switcher
      Text {
        width: parent.width
        textFormat: Text.PlainText
        text: strings.t("section.mode")
        color: Commons.Color.muted
        font.family: Style.font.family
        font.pixelSize: Style.font.caption
        font.bold: true
      }

      Flow {
        width: parent.width
        spacing: Style.space(6)

        Rectangle {
          radius: Style.space(4)
          color: root.hostMode === "normal" ? Commons.Color.accent : Commons.Color.menu.selectedBackground
          border.color: Commons.Color.popups.border
          implicitWidth: normalLbl.implicitWidth + Style.space(14)
          implicitHeight: normalLbl.implicitHeight + Style.space(8)
          Text {
            id: normalLbl
            anchors.centerIn: parent
            textFormat: Text.PlainText
            text: strings.t("mode.normal")
            color: root.hostMode === "normal" ? Commons.Color.popups.background : Commons.Color.popups.text
            font.family: Style.font.family
            font.pixelSize: Style.font.caption
            font.bold: root.hostMode === "normal"
          }
          MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.switchMode("normal") }
        }

        Rectangle {
          radius: Style.space(4)
          color: root.isPaused ? Commons.Color.urgent : Commons.Color.menu.selectedBackground
          border.color: Commons.Color.popups.border
          implicitWidth: pausedLbl.implicitWidth + Style.space(14)
          implicitHeight: pausedLbl.implicitHeight + Style.space(8)
          Text {
            id: pausedLbl
            anchors.centerIn: parent
            textFormat: Text.PlainText
            text: strings.t("mode.paused")
            color: root.isPaused ? Commons.Color.popups.background : Commons.Color.popups.text
            font.family: Style.font.family
            font.pixelSize: Style.font.caption
            font.bold: root.isPaused
          }
          MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.switchMode("paused") }
        }

        Repeater {
          model: root.profileList
          delegate: Rectangle {
            required property var modelData
            readonly property string modeVal: "profile:" + root.plain(modelData.id)
            readonly property bool selected: root.hostMode === modeVal
            radius: Style.space(4)
            color: selected ? Commons.Color.accent : Commons.Color.menu.selectedBackground
            border.color: Commons.Color.popups.border
            implicitWidth: profLbl.implicitWidth + Style.space(14)
            implicitHeight: profLbl.implicitHeight + Style.space(8)
            Text {
              id: profLbl
              anchors.centerIn: parent
              textFormat: Text.PlainText
              text: strings.t("mode.cap").arg(root.plain(modelData.label || modelData.id))
              color: selected ? Commons.Color.popups.background : Commons.Color.popups.text
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              font.bold: selected
            }
            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.switchMode(modeVal) }
          }
        }
      }

      // Recent LoRa Activity
      Text {
        width: parent.width
        textFormat: Text.PlainText
        text: strings.t("section.activity")
        color: Commons.Color.muted
        font.family: Style.font.family
        font.pixelSize: Style.font.caption
        font.bold: true
      }

      Text {
        width: parent.width
        visible: root.recentEvents.length === 0
        textFormat: Text.PlainText
        text: strings.t("activity.empty")
        color: Commons.Color.muted
        font.family: Style.font.family
        font.pixelSize: Style.font.caption
      }

      Repeater {
        model: root.recentEvents
        delegate: Text {
          required property var modelData
          width: cardColumn.width
          elide: Text.ElideRight
          textFormat: Text.PlainText
          color: Commons.Color.popups.text
          font.family: Style.font.family
          font.pixelSize: Style.font.caption
          text: root.plain(modelData.outcome) + " · " + root.plain(modelData.peer || "-")
            + " · " + root.plain(modelData.summary || modelData.reason || modelData.error || "")
        }
      }

      Text {
        width: parent.width
        visible: root.lastError.length > 0
        wrapMode: Text.Wrap
        textFormat: Text.PlainText
        color: Commons.Color.urgent
        font.family: Style.font.family
        font.pixelSize: Style.font.caption
        text: root.lastError
      }

      // Footer action buttons
      Flow {
        width: parent.width
        spacing: Style.space(6)

        Rectangle {
          radius: Style.space(4)
          color: Commons.Color.accent
          implicitWidth: mgrLbl.implicitWidth + Style.space(16)
          implicitHeight: mgrLbl.implicitHeight + Style.space(10)
          Text {
            id: mgrLbl
            anchors.centerIn: parent
            textFormat: Text.PlainText
            text: strings.t("action.manager")
            color: Commons.Color.popups.background
            font.family: Style.font.family
            font.pixelSize: Style.font.caption
            font.bold: true
          }
          MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.launchGui(false) }
        }

        Rectangle {
          radius: Style.space(4)
          color: Commons.Color.menu.selectedBackground
          border.color: Commons.Color.popups.border
          implicitWidth: pairLbl.implicitWidth + Style.space(14)
          implicitHeight: pairLbl.implicitHeight + Style.space(10)
          Text {
            id: pairLbl
            anchors.centerIn: parent
            textFormat: Text.PlainText
            text: strings.t("action.pair")
            color: Commons.Color.popups.text
            font.family: Style.font.family
            font.pixelSize: Style.font.caption
          }
          MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.launchGui(true) }
        }

        Rectangle {
          radius: Style.space(4)
          color: Commons.Color.menu.selectedBackground
          border.color: Commons.Color.popups.border
          implicitWidth: svcLbl.implicitWidth + Style.space(14)
          implicitHeight: svcLbl.implicitHeight + Style.space(10)
          Text {
            id: svcLbl
            anchors.centerIn: parent
            textFormat: Text.PlainText
            text: root.daemonActive ? strings.t("action.restartDaemon") : strings.t("action.startDaemon")
            color: Commons.Color.popups.text
            font.family: Style.font.family
            font.pixelSize: Style.font.caption
          }
          MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.restartDaemon() }
        }
      }
    }
  }
}
