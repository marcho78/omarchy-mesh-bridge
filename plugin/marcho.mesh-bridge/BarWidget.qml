import QtQuick
import QtQuick.Layouts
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

  function outcomeColor(outcome) {
    var s = String(outcome || "").toLowerCase()
    if (s === "ok" || s === "paired" || s === "allowed") return Commons.Color.accent
    if (s.indexOf("deny") >= 0 || s.indexOf("reject") >= 0 || s.indexOf("err") >= 0 || s.indexOf("fail") >= 0 || s.indexOf("paused") >= 0) {
      return Commons.Color.urgent
    }
    return Commons.Color.muted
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
    contentWidth: popup.fittedContentWidth(Style.space(332))
    contentHeight: popup.fittedContentHeight(cardColumn.implicitHeight)

    ColumnLayout {
      id: cardColumn
      width: parent.width
      spacing: Style.space(10)

      // Header lockup + live daemon badge
      RowLayout {
        Layout.fillWidth: true
        spacing: Style.space(8)

        Rectangle {
          implicitWidth: Style.space(8)
          implicitHeight: Style.space(8)
          radius: Style.space(4)
          color: root.isPaused
            ? Commons.Color.urgent
            : (root.daemonActive ? Commons.Color.accent : Commons.Color.muted)
          Behavior on color { ColorAnimation { duration: Style.duration(140); easing.type: Easing.OutCubic } }
        }

        Text {
          Layout.fillWidth: true
          textFormat: Text.PlainText
          text: strings.t("title")
          color: Commons.Color.popups.text
          font.family: Style.font.family
          font.pixelSize: Style.font.subtitle
          font.bold: true
          elide: Text.ElideRight
        }

        Rectangle {
          radius: Style.space(4)
          color: root.daemonActive
            ? Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.16)
            : Commons.Color.menu.selectedBackground
          border.width: 1
          border.color: root.daemonActive
            ? Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.34)
            : Commons.Color.popups.border
          implicitWidth: statusBadge.implicitWidth + Style.space(12)
          implicitHeight: statusBadge.implicitHeight + Style.space(6)
          Behavior on color { ColorAnimation { duration: Style.duration(140); easing.type: Easing.OutCubic } }

          Text {
            id: statusBadge
            anchors.centerIn: parent
            textFormat: Text.PlainText
            text: root.daemonActive ? strings.t("status.active") : strings.t("status.stopped")
            color: root.daemonActive ? Commons.Color.accent : Commons.Color.muted
            font.family: Style.font.family
            font.pixelSize: Style.font.caption
            font.bold: true
          }
        }
      }

      // Concise telemetry subtitle
      Text {
        Layout.fillWidth: true
        textFormat: Text.PlainText
        text: strings.tn("radios", root.peerCount).arg(Commons.I18n.formatNumber(root.peerCount))
          + "  ·  "
          + strings.tn("tasks", root.taskCount).arg(Commons.I18n.formatNumber(root.taskCount))
        color: Commons.Color.muted
        font.family: Style.font.family
        font.pixelSize: Style.font.caption
        elide: Text.ElideRight
      }

      Rectangle {
        Layout.fillWidth: true
        implicitHeight: 1
        color: Qt.rgba(Commons.Color.popups.border.r, Commons.Color.popups.border.g, Commons.Color.popups.border.b, 0.55)
      }

      // Host Mode switcher
      Text {
        Layout.fillWidth: true
        textFormat: Text.PlainText
        text: strings.t("section.mode")
        color: Commons.Color.muted
        font.family: Style.font.family
        font.pixelSize: Style.font.caption
        font.bold: true
      }

      Flow {
        Layout.fillWidth: true
        spacing: Style.space(6)

        // Normal pill
        Rectangle {
          readonly property bool selected: root.hostMode === "normal"
          radius: Style.space(4)
          color: selected
            ? Commons.Color.accent
            : (normalHover.hovered ? Commons.Color.menu.selectedBackground : "transparent")
          border.width: 1
          border.color: selected ? Commons.Color.accent : Commons.Color.popups.border
          implicitWidth: normalLbl.implicitWidth + Style.space(16)
          implicitHeight: normalLbl.implicitHeight + Style.space(10)
          Behavior on color { ColorAnimation { duration: Style.duration(140); easing.type: Easing.OutCubic } }

          HoverHandler { id: normalHover }

          Text {
            id: normalLbl
            anchors.centerIn: parent
            textFormat: Text.PlainText
            text: strings.t("mode.normal")
            color: parent.selected ? Commons.Color.popups.background : Commons.Color.popups.text
            font.family: Style.font.family
            font.pixelSize: Style.font.caption
            font.bold: parent.selected
          }

          MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: root.switchMode("normal")
          }
        }

        // Paused pill
        Rectangle {
          readonly property bool selected: root.isPaused
          radius: Style.space(4)
          color: selected
            ? Commons.Color.urgent
            : (pausedHover.hovered ? Commons.Color.menu.selectedBackground : "transparent")
          border.width: 1
          border.color: selected ? Commons.Color.urgent : Commons.Color.popups.border
          implicitWidth: pausedLbl.implicitWidth + Style.space(16)
          implicitHeight: pausedLbl.implicitHeight + Style.space(10)
          Behavior on color { ColorAnimation { duration: Style.duration(140); easing.type: Easing.OutCubic } }

          HoverHandler { id: pausedHover }

          Text {
            id: pausedLbl
            anchors.centerIn: parent
            textFormat: Text.PlainText
            text: strings.t("mode.paused")
            color: parent.selected ? Commons.Color.popups.background : Commons.Color.popups.text
            font.family: Style.font.family
            font.pixelSize: Style.font.caption
            font.bold: parent.selected
          }

          MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: root.switchMode("paused")
          }
        }

        // Profile ceiling pills
        Repeater {
          model: root.profileList
          delegate: Rectangle {
            id: capPill
            required property var modelData
            readonly property string modeVal: "profile:" + root.plain(modelData.id)
            readonly property bool selected: root.hostMode === modeVal

            radius: Style.space(4)
            color: selected
              ? Commons.Color.accent
              : (capHover.hovered ? Commons.Color.menu.selectedBackground : "transparent")
            border.width: 1
            border.color: selected ? Commons.Color.accent : Commons.Color.popups.border
            implicitWidth: profLbl.implicitWidth + Style.space(16)
            implicitHeight: profLbl.implicitHeight + Style.space(10)
            Behavior on color { ColorAnimation { duration: Style.duration(140); easing.type: Easing.OutCubic } }

            HoverHandler { id: capHover }

            Text {
              id: profLbl
              anchors.centerIn: parent
              textFormat: Text.PlainText
              text: strings.t("mode.cap").arg(root.plain(capPill.modelData.label || capPill.modelData.id))
              color: capPill.selected ? Commons.Color.popups.background : Commons.Color.popups.text
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              font.bold: capPill.selected
            }

            MouseArea {
              anchors.fill: parent
              cursorShape: Qt.PointingHandCursor
              onClicked: root.switchMode(capPill.modeVal)
            }
          }
        }
      }

      Rectangle {
        Layout.fillWidth: true
        implicitHeight: 1
        color: Qt.rgba(Commons.Color.popups.border.r, Commons.Color.popups.border.g, Commons.Color.popups.border.b, 0.55)
      }

      // Recent LoRa Activity
      Text {
        Layout.fillWidth: true
        textFormat: Text.PlainText
        text: strings.t("section.activity")
        color: Commons.Color.muted
        font.family: Style.font.family
        font.pixelSize: Style.font.caption
        font.bold: true
      }

      Text {
        Layout.fillWidth: true
        visible: root.recentEvents.length === 0
        textFormat: Text.PlainText
        text: strings.t("activity.empty")
        color: Commons.Color.muted
        font.family: Style.font.family
        font.pixelSize: Style.font.caption
        wrapMode: Text.Wrap
      }

      ColumnLayout {
        Layout.fillWidth: true
        visible: root.recentEvents.length > 0
        spacing: Style.space(6)

        Repeater {
          model: root.recentEvents
          delegate: RowLayout {
            required property var modelData
            Layout.fillWidth: true
            spacing: Style.space(8)

            Rectangle {
              implicitWidth: Style.space(6)
              implicitHeight: Style.space(6)
              radius: Style.space(3)
              color: root.outcomeColor(modelData.outcome)
            }

            Text {
              Layout.fillWidth: true
              elide: Text.ElideRight
              textFormat: Text.PlainText
              color: Commons.Color.popups.text
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              text: root.plain(modelData.outcome) + " · " + root.plain(modelData.peer || "-")
                + " · " + root.plain(modelData.summary || modelData.reason || modelData.error || "")
            }
          }
        }
      }

      // Inline error callout
      Rectangle {
        Layout.fillWidth: true
        visible: root.lastError.length > 0
        implicitHeight: errTxt.implicitHeight + Style.space(10)
        radius: Style.space(4)
        color: Qt.rgba(Commons.Color.urgent.r, Commons.Color.urgent.g, Commons.Color.urgent.b, 0.14)
        border.width: 1
        border.color: Qt.rgba(Commons.Color.urgent.r, Commons.Color.urgent.g, Commons.Color.urgent.b, 0.32)

        Text {
          id: errTxt
          anchors.fill: parent
          anchors.margins: Style.space(5)
          wrapMode: Text.Wrap
          textFormat: Text.PlainText
          color: Commons.Color.urgent
          font.family: Style.font.family
          font.pixelSize: Style.font.caption
          text: root.lastError
        }
      }

      Rectangle {
        Layout.fillWidth: true
        implicitHeight: 1
        color: Qt.rgba(Commons.Color.popups.border.r, Commons.Color.popups.border.g, Commons.Color.popups.border.b, 0.55)
      }

      // Footer action bar
      Flow {
        Layout.fillWidth: true
        spacing: Style.space(6)

        Rectangle {
          radius: Style.space(4)
          color: mgrHover.hovered
            ? Qt.tint(Commons.Color.accent, Qt.rgba(1, 1, 1, 0.12))
            : Commons.Color.accent
          implicitWidth: mgrLbl.implicitWidth + Style.space(16)
          implicitHeight: mgrLbl.implicitHeight + Style.space(10)
          Behavior on color { ColorAnimation { duration: Style.duration(140); easing.type: Easing.OutCubic } }

          HoverHandler { id: mgrHover }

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

          MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: root.launchGui(false)
          }
        }

        Rectangle {
          radius: Style.space(4)
          color: pairHover.hovered ? Commons.Color.menu.selectedBackground : "transparent"
          border.width: 1
          border.color: Commons.Color.popups.border
          implicitWidth: pairLbl.implicitWidth + Style.space(14)
          implicitHeight: pairLbl.implicitHeight + Style.space(10)
          Behavior on color { ColorAnimation { duration: Style.duration(140); easing.type: Easing.OutCubic } }

          HoverHandler { id: pairHover }

          Text {
            id: pairLbl
            anchors.centerIn: parent
            textFormat: Text.PlainText
            text: strings.t("action.pair")
            color: Commons.Color.popups.text
            font.family: Style.font.family
            font.pixelSize: Style.font.caption
          }

          MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: root.launchGui(true)
          }
        }

        Rectangle {
          radius: Style.space(4)
          color: svcHover.hovered ? Commons.Color.menu.selectedBackground : "transparent"
          border.width: 1
          border.color: Commons.Color.popups.border
          implicitWidth: svcLbl.implicitWidth + Style.space(14)
          implicitHeight: svcLbl.implicitHeight + Style.space(10)
          Behavior on color { ColorAnimation { duration: Style.duration(140); easing.type: Easing.OutCubic } }

          HoverHandler { id: svcHover }

          Text {
            id: svcLbl
            anchors.centerIn: parent
            textFormat: Text.PlainText
            text: root.daemonActive ? strings.t("action.restartDaemon") : strings.t("action.startDaemon")
            color: Commons.Color.popups.text
            font.family: Style.font.family
            font.pixelSize: Style.font.caption
          }

          MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: root.restartDaemon()
          }
        }
      }
    }
  }
}
