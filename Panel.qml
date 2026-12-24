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

  function applyInlineFactor(rawText, inputItem) {
    var trimmed = String(rawText || "").trim()
    var n = Number(trimmed)
    if (!isFinite(n) || n <= 0 || n > 200) {
      if (inputItem) inputItem.text = String(root.cldFactor)
      return
    }
    var rounded = Math.round(n * 100) / 100
    root.cldFactorOverride = rounded
    if (inputItem) inputItem.text = String(rounded)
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
    root.verticalBar
  )

  readonly property string tooltip: Model.tooltipText(root.marketState, root.loading)

  readonly property string barChangeText: {
    var m = root.marketState && root.marketState.ok ? (root.marketState.jkm || root.marketState.cld) : null
    return m && m.changeText ? m.changeText : ""
  }
  readonly property int barDirection: {
    var m = root.marketState && root.marketState.ok ? (root.marketState.jkm || root.marketState.cld) : null
    return m ? m.direction : 0
  }

  readonly property color fgColor: root.bar ? root.bar.foreground : Commons.Color.foreground
  readonly property color mutedColor: root.bar ? Qt.darker(root.bar.foreground, 1.35) : Commons.Color.muted
  readonly property bool isLightTheme: fgColor.hslLightness < 0.5
  readonly property color upColor: isLightTheme ? "#15803d" : "#4ade80"
  readonly property color downColor: isLightTheme ? "#dc2626" : "#f87171"
  readonly property string monoFont: root.bar ? root.bar.fontFamily : Style.font.family

  // Shared column metrics: Name (+ CLD factor) | Price (right) + Unit (left) | Delta % (right)
  readonly property real sidePad: Style.space(16)
  readonly property real deltaColWidth: Style.space(62)
  readonly property real unitColWidth: Style.space(88)
  readonly property real priceNumWidth: Style.space(64)
  readonly property real priceUnitGap: Style.space(6)
  readonly property real colGap: Style.space(10)
  readonly property real unitRightInset: sidePad + deltaColWidth + colGap
  readonly property real valueSlotWidth: priceNumWidth + priceUnitGap + unitColWidth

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
          root.lastError = "RETRY"
        }
        root.loading = false
      }
    }
    onExited: function(exitCode) {
      if (exitCode !== 0 && root.loading) {
        root.loading = false
        root.lastError = "RETRY"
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
    contentWidth: panel.fittedContentWidth(Style.space(440))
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
          spacing: Style.space(8)

          // ---- Header row: Title | Top-right clickable UPDATED status ----
          Item {
            width: parent.width
            height: Style.space(28)

            Text {
              anchors.left: parent.left
              anchors.leftMargin: root.sidePad
              anchors.right: refreshStatusBtn.left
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

            Rectangle {
              id: refreshStatusBtn
              anchors.right: parent.right
              anchors.rightMargin: root.sidePad
              anchors.verticalCenter: parent.verticalCenter
              width: refreshStatusLabel.implicitWidth + Style.space(10)
              height: Style.space(22)
              radius: Style.space(4)
              color: refreshMouse.containsMouse ? Qt.rgba(1, 1, 1, 0.12) : "transparent"

              Text {
                id: refreshStatusLabel
                anchors.centerIn: parent
                text: {
                  if (root.loading) return "UPDATING..."
                  if (root.lastError !== "") return root.lastError
                  return root.marketState.ok ? "UPDATED" : "UPDATE"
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
          }

          // ---- Gas rows (no section header) ----
          Column {
            width: parent.width
            spacing: Style.space(4)

            PanelSeparator { foreground: root.fgColor }

            Repeater {
              model: root.marketState.gasRows

              Item {
                id: gasRowItem
                required property var modelData
                property bool hoverFlipped: false
                readonly property bool showAlt: modelData.isCld === true && (hoverFlipped || factorInput.activeFocus)
                width: contentColumn.width
                height: Style.space(24)

                // Col 3 (Right): Delta %
                Text {
                  id: gasDeltaText
                  anchors.right: parent.right
                  anchors.rightMargin: root.sidePad
                  anchors.verticalCenter: parent.verticalCenter
                  width: root.deltaColWidth
                  horizontalAlignment: Text.AlignRight
                  visible: modelData.changeText !== ""
                  text: modelData.changeText
                  textFormat: Text.PlainText
                  color: modelData.direction > 0
                    ? root.upColor
                    : (modelData.direction < 0 ? root.downColor : root.mutedColor)
                  font.family: root.monoFont
                  font.pixelSize: Style.font.bodySmall
                }

                // Col 2 (Middle): Price (right-aligned) + Unit (left-aligned), flips to RMB on hover for CLD
                Item {
                  id: gasValueSlot
                  anchors.right: parent.right
                  anchors.rightMargin: root.unitRightInset
                  anchors.verticalCenter: parent.verticalCenter
                  width: root.valueSlotWidth
                  height: parent.height

                  // Front face: primary quote (e.g., 20.901 USD/MMBtu)
                  Item {
                    id: frontFace
                    anchors.fill: parent
                    opacity: gasRowItem.showAlt ? 0 : 1
                    Behavior on opacity { NumberAnimation { duration: 120 } }
                    transform: Rotation {
                      origin.x: frontFace.width / 2
                      origin.y: frontFace.height / 2
                      axis { x: 1; y: 0; z: 0 }
                      angle: gasRowItem.showAlt ? 90 : 0
                      Behavior on angle { NumberAnimation { duration: 150; easing.type: Easing.InOutCubic } }
                    }

                    Text {
                      id: gasUnitText
                      anchors.right: parent.right
                      anchors.verticalCenter: parent.verticalCenter
                      width: root.unitColWidth
                      horizontalAlignment: Text.AlignLeft
                      elide: Text.ElideRight
                      text: modelData.unit
                      textFormat: Text.PlainText
                      color: root.fgColor
                      font.family: root.monoFont
                      font.pixelSize: Style.font.body
                      font.bold: true
                    }

                    Text {
                      id: gasPriceText
                      anchors.right: gasUnitText.left
                      anchors.rightMargin: root.priceUnitGap
                      anchors.verticalCenter: parent.verticalCenter
                      width: root.priceNumWidth
                      horizontalAlignment: Text.AlignRight
                      elide: Text.ElideRight
                      text: modelData.priceText
                      textFormat: Text.PlainText
                      color: root.fgColor
                      font.family: root.monoFont
                      font.pixelSize: Style.font.body
                      font.bold: true
                    }
                  }

                  // Back face (CLD only): RMB/ton quote (e.g., 7193 元/吨)
                  Item {
                    id: backFace
                    anchors.fill: parent
                    visible: modelData.isCld === true
                    opacity: gasRowItem.showAlt ? 1 : 0
                    Behavior on opacity { NumberAnimation { duration: 120 } }
                    transform: Rotation {
                      origin.x: backFace.width / 2
                      origin.y: backFace.height / 2
                      axis { x: 1; y: 0; z: 0 }
                      angle: gasRowItem.showAlt ? 0 : -90
                      Behavior on angle { NumberAnimation { duration: 150; easing.type: Easing.InOutCubic } }
                    }

                    Text {
                      id: altUnitText
                      anchors.right: parent.right
                      anchors.verticalCenter: parent.verticalCenter
                      width: root.unitColWidth
                      horizontalAlignment: Text.AlignLeft
                      elide: Text.ElideRight
                      text: modelData.altUnit
                      textFormat: Text.PlainText
                      color: root.fgColor
                      font.family: root.monoFont
                      font.pixelSize: Style.font.body
                      font.bold: true
                    }

                    Text {
                      id: altPriceText
                      anchors.right: altUnitText.left
                      anchors.rightMargin: root.priceUnitGap
                      anchors.verticalCenter: parent.verticalCenter
                      width: root.priceNumWidth
                      horizontalAlignment: Text.AlignRight
                      elide: Text.ElideRight
                      text: modelData.altPriceText
                      textFormat: Text.PlainText
                      color: root.fgColor
                      font.family: root.monoFont
                      font.pixelSize: Style.font.body
                      font.bold: true
                    }
                  }

                  MouseArea {
                    anchors.fill: parent
                    enabled: modelData.isCld === true
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onEntered: gasRowItem.hoverFlipped = true
                    onExited: gasRowItem.hoverFlipped = false
                    onClicked: gasRowItem.hoverFlipped = !gasRowItem.hoverFlipped
                  }
                }

                // Col 1 (Left): Ticker / Name (CLD shows "CLD - 6.69 |" followed by factor box)
                Text {
                  id: gasNameText
                  anchors.left: parent.left
                  anchors.leftMargin: root.sidePad
                  anchors.verticalCenter: parent.verticalCenter
                  width: modelData.isCld === true ? implicitWidth : Math.max(0, gasValueSlot.x - root.sidePad - root.colGap)
                  elide: Text.ElideRight
                  text: modelData.name
                  textFormat: Text.PlainText
                  color: root.mutedColor
                  font.family: root.monoFont
                  font.pixelSize: Style.font.body
                }

                // Compact inline editable factor box right after "CLD - 6.69 |"
                Rectangle {
                  id: factorBox
                  anchors.left: gasNameText.right
                  anchors.leftMargin: Style.space(5)
                  anchors.verticalCenter: parent.verticalCenter
                  visible: modelData.isCld === true
                  width: Style.space(40)
                  height: Style.space(18)
                  radius: Style.space(4)
                  color: factorInput.activeFocus ? Qt.rgba(1, 1, 1, 0.14) : Qt.rgba(1, 1, 1, 0.06)
                  border.width: 1
                  border.color: factorInput.activeFocus ? root.fgColor : Qt.rgba(1, 1, 1, 0.2)

                  TextInput {
                    id: factorInput
                    anchors.fill: parent
                    anchors.leftMargin: Style.space(3)
                    anchors.rightMargin: Style.space(3)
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
                      root.applyInlineFactor(text, factorInput)
                      keyCatcher.forceActiveFocus()
                    }
                    onEditingFinished: {
                      root.applyInlineFactor(text, factorInput)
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

          // ---- Oil rows (no section header) ----
          Column {
            width: parent.width
            spacing: Style.space(4)

            PanelSeparator { foreground: root.fgColor }

            Repeater {
              model: root.marketState.oilRows

              Item {
                required property var modelData
                width: contentColumn.width
                height: Style.space(24)

                Text {
                  id: oilDeltaText
                  anchors.right: parent.right
                  anchors.rightMargin: root.sidePad
                  anchors.baseline: oilPriceText.baseline
                  width: root.deltaColWidth
                  horizontalAlignment: Text.AlignRight
                  visible: modelData.changeText !== ""
                  text: modelData.changeText
                  textFormat: Text.PlainText
                  color: modelData.direction > 0
                    ? root.upColor
                    : (modelData.direction < 0 ? root.downColor : root.mutedColor)
                  font.family: root.monoFont
                  font.pixelSize: Style.font.bodySmall
                }

                Text {
                  id: oilUnitText
                  anchors.right: parent.right
                  anchors.rightMargin: root.unitRightInset
                  anchors.baseline: oilPriceText.baseline
                  width: root.unitColWidth
                  horizontalAlignment: Text.AlignLeft
                  elide: Text.ElideRight
                  text: modelData.unit
                  textFormat: Text.PlainText
                  color: root.fgColor
                  font.family: root.monoFont
                  font.pixelSize: Style.font.body
                  font.bold: true
                }

                Text {
                  id: oilPriceText
                  anchors.right: oilUnitText.left
                  anchors.rightMargin: root.priceUnitGap
                  anchors.verticalCenter: parent.verticalCenter
                  width: root.priceNumWidth
                  horizontalAlignment: Text.AlignRight
                  elide: Text.ElideRight
                  text: modelData.priceText
                  textFormat: Text.PlainText
                  color: root.fgColor
                  font.family: root.monoFont
                  font.pixelSize: Style.font.body
                  font.bold: true
                }

                Text {
                  anchors.left: parent.left
                  anchors.leftMargin: root.sidePad
                  anchors.right: oilPriceText.left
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
