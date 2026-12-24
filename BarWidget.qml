import QtQuick
import qs.Commons
import qs.Ui

// Bar host for Energy Watcher.
// Owns the bar slot and pill button; Panel.qml owns data lifecycle and dropdown UI.
BarWidget {
  id: root
  moduleName: "io.github.oliverzhangbuild.energy-watcher"

  readonly property string rawLabel: panelLoader.item ? panelLoader.item.label : "JKM --.--"
  readonly property var labelParts: rawLabel.split(" ")
  readonly property string barTicker: labelParts.length > 0 ? labelParts[0] : "JKM"
  readonly property string barPrice: labelParts.length > 1 ? labelParts.slice(1).join(" ") : ""
  readonly property string barChangeText: panelLoader.item ? panelLoader.item.barChangeText : ""
  readonly property int barDirection: panelLoader.item ? panelLoader.item.barDirection : 0
  readonly property bool isLightBar: button.foreground.hslLightness < 0.5
  readonly property color upColor: isLightBar ? "#15803d" : "#4ade80"
  readonly property color downColor: isLightBar ? "#dc2626" : "#f87171"
  readonly property color flatColor: Qt.rgba(button.foreground.r, button.foreground.g, button.foreground.b, 0.6)

  function injectPanel() {
    var target = panelLoader.item
    if (!target) return
    if ("bar" in target) target.bar = root.bar
    if ("settings" in target) target.settings = root.settings
    if ("anchorItem" in target) target.anchorItem = button
    if ("hostWidget" in target) target.hostWidget = root
    if ("verticalBar" in target) target.verticalBar = root.vertical
  }

  function refresh() {
    if (panelLoader.item && panelLoader.item.refresh) panelLoader.item.refresh()
  }

  function togglePanel() {
    if (panelLoader.item && panelLoader.item.toggle) panelLoader.item.toggle()
  }

  // Shape contract for omarchy-shell summon/hide/toggle routing.
  readonly property bool opened: panelLoader.item ? panelLoader.item.opened === true : false

  function open() {
    if (panelLoader.item && panelLoader.item.openFromHotkey) panelLoader.item.openFromHotkey()
  }

  function close() {
    if (panelLoader.item && panelLoader.item.close) panelLoader.item.close()
  }

  readonly property bool popoutSwitchClosing: panelLoader.item ? panelLoader.item.popoutSwitchClosing === true : false

  function closeForPopoutSwitch() {
    if (panelLoader.item) panelLoader.item.closeForPopoutSwitch()
  }

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  onBarChanged: injectPanel()
  onSettingsChanged: injectPanel()
  onVerticalChanged: injectPanel()

  Loader {
    id: panelLoader
    active: true
    source: Qt.resolvedUrl("Panel.qml")
    visible: false
    onLoaded: {
      root.injectPanel()
      Qt.callLater(root.injectPanel)
    }
  }

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    labelVisible: false
    hasVisualContent: true
    fixedWidth: root.vertical ? -1 : content.implicitWidth + Style.space(17)
    active: root.opened
    tooltipText: panelLoader.item ? panelLoader.item.tooltip : "Energy Watcher"
    Accessible.role: Accessible.Button
    Accessible.name: root.opened ? "Close Energy Markets" : "Open Energy Markets"

    onPressed: function(buttonCode) {
      if (buttonCode === Qt.MiddleButton) root.refresh()
      else if (buttonCode === Qt.LeftButton) root.togglePanel()
    }

    Row {
      id: content
      scale: button.pressScale || 1
      anchors.centerIn: parent
      spacing: Style.space(6)

      Text {
        anchors.verticalCenter: parent.verticalCenter
        textFormat: Text.PlainText
        text: root.barTicker
        color: button.foreground
        font.family: button.fontFamily
        font.pixelSize: button.fontSize
        font.bold: true
      }

      Text {
        visible: !root.vertical && root.barPrice !== ""
        anchors.verticalCenter: parent.verticalCenter
        textFormat: Text.PlainText
        text: root.barPrice
        color: button.foreground
        font.family: button.fontFamily
        font.pixelSize: button.fontSize
      }

      Text {
        visible: !root.vertical && root.barChangeText !== ""
        anchors.verticalCenter: parent.verticalCenter
        textFormat: Text.PlainText
        text: root.barChangeText
        color: root.barDirection > 0
          ? root.upColor
          : (root.barDirection < 0 ? root.downColor : root.flatColor)
        font.family: button.fontFamily
        font.pixelSize: button.fontSize
      }
    }
  }
}
