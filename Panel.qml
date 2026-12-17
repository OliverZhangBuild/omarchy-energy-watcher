import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

// Data lifecycle and dropdown panel UI for Energy Watcher.
// Hosted invisibly by BarWidget.qml; renders live market quotes in a KeyboardPanel.
Panel {
  id: root
  moduleName: "io.github.oliverzhangbuild.energy-watcher"
  ipcTarget: "io.github.oliverzhangbuild.energy-watcher"
  manageIpc: false

  property var anchorItem: null
  property var hostWidget: null
  property bool verticalBar: false
  property bool openedFromHotkey: false

  readonly property var barIdentity: hostWidget || root

  // Settings with safe defaults
  readonly property int refreshMinutes: {
    var v = root.settings && root.settings.refreshIntervalMin !== undefined
      ? Number(root.settings.refreshIntervalMin)
      : 15
    if (!isFinite(v) || v < 1) return 15
    return Math.min(120, Math.round(v))
  }
  readonly property int rotateSeconds: {
    var v = root.settings && root.settings.rotateIntervalSec !== undefined
      ? Number(root.settings.rotateIntervalSec)
      : 5
    if (!isFinite(v) || v < 2) return 5
    return Math.min(60, Math.round(v))
  }
  readonly property real settingsCldFactor: Model.resolveCldFactor(
    root.settings && root.settings.cldConversionFactor !== undefined
      ? root.settings.cldConversionFactor
      : Model.DEFAULT_CLD_FACTOR
  )
  // Local override allows instant inline editing before omarchy bar set finishes persisting.
  property real cldFactorOverride: -1
  readonly property real cldFactor: cldFactorOverride > 0 ? cldFactorOverride : settingsCldFactor
  readonly property bool compactBar: root.settings && root.settings.compactBar === true

  // Data state (last-good values remain visible if a refresh fails)
  property var marketState: Model.emptyState()
  property int tickerIndex: 0
  property bool loading: false
  property string lastError: ""

  onSettingsCldFactorChanged: {
    cldFactorOverride = -1
    if (root.marketState && root.marketState.ok) {
      root.marketState = Model.withCldFactor(root.marketState, root.cldFactor)
    }
  }

  onCldFactorChanged: {
    if (root.marketState && root.marketState.ok) {
      root.marketState = Model.withCldFactor(root.marketState, root.cldFactor)
    }
  }

  function applyInlineFactor(rawText) {
    var trimmed = String(rawText || "").trim()
    var n = Number(trimmed)
    if (!isFinite(n) || n <= 0 || n > 200) {
      factorInput.text = String(root.cldFactor)
      return
    }
    var rounded = Math.round(n * 100) / 100
    root.cldFactorOverride = rounded
    factorInput.text = String(rounded)
    if (!saveFactorProc.running) {
      saveFactorProc.command = [
        "omarchy", "bar", "set",
        root.moduleName,
        "cldConversionFactor",
        JSON.stringify(String(rounded)),
        "--json"
      ]
      saveFactorProc.running = true
    }
  }

  readonly property string scriptPath: {
    var url = Qt.resolvedUrl("fetch_energy.py").toString()
    if (url.indexOf("file://") === 0) {
      return decodeURIComponent(url.slice(7))
    }
    return url
  }

  readonly property string label: Model.pillText(
    root.marketState,
    root.compactBar,
    root.verticalBar,
    root.loading,
    root.tickerIndex
  )

  readonly property string tooltip: Model.tooltipText(root.marketState, root.loading)

  readonly property color fgColor: root.bar ? root.bar.foreground : Commons.Color.foreground
  readonly property color mutedColor: root.bar ? Qt.darker(root.bar.foreground, 1.35) : Commons.Color.muted
  readonly property string monoFont: root.bar ? root.bar.fontFamily : Style.font.family

  // Shared column widths so Name, Delta %, and Price+Unit align vertically across every row.
  readonly property real priceColWidth: Style.space(152)
  readonly property real deltaColWidth: Style.space(66)
  readonly property real colGap: Style.space(10)

  function open() {
    openedFromHotkey = false
    root.controller.show()
    if (!root.marketState.ok && !root.loading) root.refresh()
  }

  function openFromHotkey() {
    openedFromHotkey = true
    root.controller.show()
    if (!root.marketState.ok && !root.loading) root.refresh()
  }

  function close() {
    root.controller.hide()
  }

  function toggle() {
    if (root.opened) root.close()
    else root.openFromHotkey()
  }

  function switchPanel(direction) {
    if (root.bar && typeof root.bar.switchPanelFrom === "function")
      return root.bar.switchPanelFrom(root.barIdentity, direction)
    return false
  }

  function refresh() {
    if (fetchProc.running) return
    root.loading = true
    root.lastError = ""
    fetchProc.running = true
  }

  Process {
    id: fetchProc
    command: ["python3", root.scriptPath]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var parsed = Model.parseSnapshot(text, root.cldFactor)
        if (parsed && parsed.ok) {
          root.marketState = parsed
          root.lastError = ""
        } else {
          root.lastError = "Retry"
        }
        root.loading = false
      }
    }
    onExited: function(exitCode) {
      if (exitCode !== 0 && root.loading) {
        root.loading = false
        root.lastError = "Retry"
      }
    }
  }

  Process {
    id: saveFactorProc
  }

  Timer {
    interval: root.refreshMinutes * 60 * 1000
    running: true
    repeat: true
    triggeredOnStart: true
    onTriggered: root.refresh()
  }

  Timer {
    interval: root.rotateSeconds * 1000
    running: root.marketState.ok
    repeat: true
    onTriggered: root.tickerIndex = (root.tickerIndex + 1) % 2
  }

  IpcHandler {
    target: root.ipcTarget

    function open(): void { root.openFromHotkey() }
    function close(): void { root.close() }
    function show(): void { root.openFromHotkey() }
    function hide(): void { root.close() }
    function toggle(): void { root.toggle() }
    function refresh(): void {
      if (root.hostWidget && typeof root.hostWidget.broadcast === "function")
        root.hostWidget.broadcast("refresh")
      else root.refresh()
    }
  }

  KeyboardPanel {
    id: panel
    anchorItem: root.anchorItem
    owner: root.barIdentity
    bar: root.bar
    open: root.opened
    centerOnBar: true
    focusTarget: keyCatcher
    contentWidth: panel.fittedContentWidth(Style.space(400))
    contentHeight: panel.fittedContentHeight(contentColumn.implicitHeight)

    PanelKeyCatcher {
      id: keyCatcher
      anchors.fill: parent
      onCloseRequested: root.close()
      onTabRequested: function(direction) { root.switchPanel(direction) }

      Flickable {
        anchors.fill: parent
        contentWidth: width
        contentHeight: contentColumn.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        interactive: contentHeight > height

        Column {
          id: contentColumn
          width: parent.width
          spacing: Style.space(10)

          // ---- Header row: Title | Click-to-refresh Date/Time | Inline CLD Factor ----
          Item {
            width: parent.width
            height: Style.space(28)

            Text {
              anchors.left: parent.left
              anchors.leftMargin: Style.space(16)
              anchors.right: headerControls.left
              anchors.rightMargin: Style.space(8)
              anchors.verticalCenter: parent.verticalCenter
              elide: Text.ElideRight
              text: "ENERGY MARKETS"
              textFormat: Text.PlainText
              color: root.fgColor
              font.family: root.monoFont
              font.pixelSize: Style.font.title
              font.bold: true
              font.letterSpacing: 1
            }

            Row {
              id: headerControls
              anchors.right: parent.right
              anchors.rightMargin: Style.space(16)
              anchors.verticalCenter: parent.verticalCenter
              spacing: Style.space(8)

              // Clickable timestamp acts as the manual refresh button
              Rectangle {
                id: refreshDateBtn
                anchors.verticalCenter: parent.verticalCenter
                width: refreshDateLabel.implicitWidth + Style.space(10)
                height: Style.space(22)
                radius: Style.space(4)
                color: refreshMouse.containsMouse ? Qt.rgba(1, 1, 1, 0.12) : "transparent"

                Text {
                  id: refreshDateLabel
                  anchors.centerIn: parent
                  text: {
                    if (root.loading) return "Refreshing…"
                    if (root.lastError !== "") return root.lastError
                    return root.marketState.updatedAt !== "" ? root.marketState.updatedAt : "Refresh"
                  }
                  textFormat: Text.PlainText
                  color: root.lastError !== ""
                    ? "#f87171"
                    : (refreshMouse.containsMouse ? root.fgColor : root.mutedColor)
                  font.family: root.monoFont
                  font.pixelSize: Style.font.bodySmall
                }

                MouseArea {
                  id: refreshMouse
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onClicked: root.refresh()
                }
              }

              // Inline editable CLD conversion factor
              Row {
                anchors.verticalCenter: parent.verticalCenter
                spacing: Style.space(4)

                Text {
                  anchors.verticalCenter: parent.verticalCenter
                  text: "×"
                  textFormat: Text.PlainText
                  color: root.mutedColor
                  font.family: root.monoFont
                  font.pixelSize: Style.font.bodySmall
                }

                Rectangle {
                  width: Style.space(52)
                  height: Style.space(22)
                  radius: Style.space(4)
                  color: factorInput.activeFocus ? Qt.rgba(1, 1, 1, 0.14) : Qt.rgba(1, 1, 1, 0.06)
                  border.width: 1
                  border.color: factorInput.activeFocus ? root.fgColor : Qt.rgba(1, 1, 1, 0.2)

                  TextInput {
                    id: factorInput
                    anchors.fill: parent
                    anchors.leftMargin: Style.space(4)
                    anchors.rightMargin: Style.space(4)
                    verticalAlignment: TextInput.AlignVCenter
                    horizontalAlignment: TextInput.AlignHCenter
                    text: String(root.cldFactor)
                    color: root.fgColor
                    selectionColor: Qt.rgba(1, 1, 1, 0.28)
                    selectedTextColor: root.fgColor
                    font.family: root.monoFont
                    font.pixelSize: Style.font.bodySmall
                    maximumLength: 8
                    selectByMouse: true
                    clip: true

                    onAccepted: {
                      root.applyInlineFactor(text)
                      keyCatcher.forceActiveFocus()
                    }
                    onEditingFinished: {
                      root.applyInlineFactor(text)
                    }
                    Keys.onEscapePressed: function(event) {
                      text = String(root.cldFactor)
                      keyCatcher.forceActiveFocus()
                      event.accepted = true
                    }
                  }
                }
              }
            }
          }

          // ---- LNG & Natural Gas section ----
          Column {
            width: parent.width
            spacing: Style.space(4)

            PanelSeparator { foreground: root.fgColor }

            PanelSectionHeader {
              text: "LNG & NATURAL GAS"
              leftPadding: Style.space(16)
              foreground: root.fgColor
              fontFamily: root.monoFont
            }

            Repeater {
              model: root.marketState.gasRows

              Item {
                required property var modelData
                width: contentColumn.width
                height: Style.space(24)

                Text {
                  id: gasPriceText
                  anchors.right: parent.right
                  anchors.rightMargin: Style.space(16)
                  anchors.verticalCenter: parent.verticalCenter
                  width: root.priceColWidth
                  horizontalAlignment: Text.AlignRight
                  elide: Text.ElideRight
                  text: modelData.unit !== ""
                    ? (modelData.priceText + " " + modelData.unit)
                    : modelData.priceText
                  textFormat: Text.PlainText
                  color: root.fgColor
                  font.family: root.monoFont
                  font.pixelSize: Style.font.body
                  font.bold: true
                }

                Text {
                  id: gasDeltaText
                  anchors.right: gasPriceText.left
                  anchors.rightMargin: root.colGap
                  anchors.baseline: gasPriceText.baseline
                  width: root.deltaColWidth
                  horizontalAlignment: Text.AlignRight
                  visible: modelData.changeText !== ""
                  text: modelData.changeText
                  textFormat: Text.PlainText
                  color: modelData.direction > 0
                    ? "#4ade80"
                    : (modelData.direction < 0 ? "#f87171" : root.mutedColor)
                  font.family: root.monoFont
                  font.pixelSize: Style.font.bodySmall
                }

                Text {
                  anchors.left: parent.left
                  anchors.leftMargin: Style.space(16)
                  anchors.right: gasDeltaText.left
                  anchors.rightMargin: root.colGap
                  anchors.baseline: gasPriceText.baseline
                  elide: Text.ElideRight
                  text: modelData.name
                  textFormat: Text.PlainText
                  color: root.mutedColor
                  font.family: root.monoFont
                  font.pixelSize: Style.font.body
                }
              }
            }
          }

          // ---- Crude Oil & FX section ----
          Column {
            width: parent.width
            spacing: Style.space(4)

            PanelSeparator { foreground: root.fgColor }

            PanelSectionHeader {
              text: "CRUDE OIL & FX"
              leftPadding: Style.space(16)
              foreground: root.fgColor
              fontFamily: root.monoFont
            }

            Repeater {
              model: root.marketState.oilRows

              Item {
                required property var modelData
                width: contentColumn.width
                height: Style.space(24)

                Text {
                  id: oilPriceText
                  anchors.right: parent.right
                  anchors.rightMargin: Style.space(16)
                  anchors.verticalCenter: parent.verticalCenter
                  width: root.priceColWidth
                  horizontalAlignment: Text.AlignRight
                  elide: Text.ElideRight
                  text: modelData.unit !== ""
                    ? (modelData.priceText + " " + modelData.unit)
                    : modelData.priceText
                  textFormat: Text.PlainText
                  color: root.fgColor
                  font.family: root.monoFont
                  font.pixelSize: Style.font.body
                  font.bold: true
                }

                Text {
                  id: oilDeltaText
                  anchors.right: oilPriceText.left
                  anchors.rightMargin: root.colGap
                  anchors.baseline: oilPriceText.baseline
                  width: root.deltaColWidth
                  horizontalAlignment: Text.AlignRight
                  visible: modelData.changeText !== ""
                  text: modelData.changeText
                  textFormat: Text.PlainText
                  color: modelData.direction > 0
                    ? "#4ade80"
                    : (modelData.direction < 0 ? "#f87171" : root.mutedColor)
                  font.family: root.monoFont
                  font.pixelSize: Style.font.bodySmall
                }

                Text {
                  anchors.left: parent.left
                  anchors.leftMargin: Style.space(16)
                  anchors.right: oilDeltaText.left
                  anchors.rightMargin: root.colGap
                  anchors.baseline: oilPriceText.baseline
                  elide: Text.ElideRight
                  text: modelData.name
                  textFormat: Text.PlainText
                  color: root.mutedColor
                  font.family: root.monoFont
                  font.pixelSize: Style.font.body
                }
              }
            }
          }

          Item { width: 1; height: Style.space(4) }
        }
      }
    }
  }
}
