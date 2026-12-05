import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

// OneDrive bar widget for the OneDrive Client for Linux (abraunegg), modelled
// on Omarchy's own Dropbox widget. Click: panel. Right-click: refresh.
// Middle-click: open the OneDrive folder.
Panel {
  id: root
  moduleName: "gittyio.onedrive"
  // A second widget for another account gets its own IPC name.
  ipcTarget: onedrive.serviceName === "onedrive" ? "gittyio.onedrive" : "gittyio.onedrive." + onedrive.serviceName.replace(/[^A-Za-z0-9_-]/g, "-")
  manageIpc: false

  readonly property Item panelFlick: panel.loadedContent ? panel.loadedContent.panelFlick : null
  readonly property Item fileColumn: panel.loadedContent ? panel.loadedContent.fileColumn : null

  readonly property string pluginDir: String(Qt.resolvedUrl(".")).replace(/^file:\/\//, "").replace(/\/$/, "")
  readonly property color foreground: bar ? bar.foreground : Commons.Color.foreground
  readonly property color urgent: bar ? bar.urgent : Commons.Color.urgent
  readonly property color dim: Qt.darker(foreground, 1.55)
  readonly property string fontFamily: bar ? bar.fontFamily : Style.font.family

  readonly property string syncState: onedrive.shownState
  readonly property int problemCount: onedrive.problems.length
  readonly property bool problem: syncState === "error" || syncState === "notInstalled"
    || syncState === "serviceMissing" || onedrive.readError !== ""
    || (problemCount > 0 && syncState !== "paused")
  readonly property color barIconColor: problem ? urgent
    : (syncState === "paused" || syncState === "offline" ? Qt.darker(barForeground, 1.55) : barForeground)

  property double nowMs: Date.now()
  property string message: ""
  property bool messageIsError: false
  property bool cursorActive: false
  property int fileIndex: 0
  property bool picking: false

  readonly property string lastSyncedText: onedrive.lastSync
    ? strings.t("lastSynced").arg(Model.relativeTime(onedrive.lastSync, nowMs, root.timeText)) : ""
  readonly property string statusLine: onedrive.readError !== "" ? strings.t("readFailed")
    : problemCount > 0 && syncState === "synced"
      ? strings.tn("problems.count", problemCount).arg(Commons.I18n.formatNumber(problemCount, 0))
      : strings.t("state." + syncState)

  // "just now" has no %1, and .arg() on it logs a Qt warning on every refresh.
  function timeText(key, n) {
    var text = strings.tn(key, n)
    return text.indexOf("%1") >= 0 ? text.arg(Commons.I18n.formatNumber(n, 0)) : text
  }

  function say(text, isError) {
    message = text
    messageIsError = isError === true
    messageTimer.restart()
  }

  function moveCursor(dy) {
    if (onedrive.files.length === 0) return
    if (!cursorActive) { cursorActive = true; fileIndex = 0; return }
    fileIndex = Math.max(0, Math.min(onedrive.files.length - 1, fileIndex + dy))
    scrollCursorIntoView()
  }

  function scrollCursorIntoView() {
    if (!panelFlick || !fileColumn || fileIndex >= fileColumn.children.length) return
    var item = fileColumn.children[fileIndex]
    Qt.callLater(function() {
      if (!item || !panelFlick) return
      var top = item.mapToItem(panelFlick.contentItem, 0, 0).y
      var bottom = top + item.height
      if (top < panelFlick.contentY) panelFlick.contentY = Math.max(0, top - Style.space(6))
      else if (bottom > panelFlick.contentY + panelFlick.height)
        panelFlick.contentY = Math.min(Math.max(0, panelFlick.contentHeight - panelFlick.height), bottom + Style.space(6) - panelFlick.height)
    })
  }

  function chooseFolders() {
    if (!panel.loadedContent || !onedrive.pickerEnabled || !onedrive.canControl) return
    picking = true
    if (panelFlick) panelFlick.contentY = 0
    panel.loadedContent.picker.start()
  }

  // /home/me/OneDrive → ~/OneDrive, but never /home/me2/… → ~2/…
  function tildePath(p) {
    var home = String(Quickshell.env("HOME") || "")
    if (home === "" || home === "/") return p
    if (p === home) return "~"
    return p.indexOf(home + "/") === 0 ? "~" + p.slice(home.length) : p
  }

  function syncNow() {
    onedrive.syncNow()
    say(strings.t("syncNowStarted"), false)
  }

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  onOpenedChanged: if (opened) {
    cursorActive = false
    picking = false
    nowMs = Date.now()
    if (panelFlick) panelFlick.contentY = 0
    onedrive.refresh()
    Qt.callLater(function() { if (panel.loadedContent) panel.loadedContent.forceActiveFocus() })
  }

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  Service {
    id: onedrive
    settings: root.settings
    pluginDir: root.pluginDir
  }

  Connections {
    target: onedrive
    function onActionErrorChanged() {
      if (onedrive.actionError !== "") root.say(strings.t("commandFailed").arg(onedrive.actionError), true)
    }
    function onFilesChanged() {
      if (root.fileIndex >= onedrive.files.length) root.fileIndex = Math.max(0, onedrive.files.length - 1)
    }
  }

  Timer {
    id: messageTimer
    interval: 5000
    onTriggered: root.message = ""
  }

  Timer {
    interval: 30000
    repeat: true
    running: root.opened
    onTriggered: root.nowMs = Date.now()
  }

  ShellIpc {
    target: root.ipcTarget
    function open(): void { root.open() }
    function close(): void { root.close() }
    function show(): void { root.open() }
    function hide(): void { root.close() }
    function toggle(): void { root.toggle() }
    function refresh(): string { onedrive.refresh(); return "ok" }
    function status(): string { return onedrive.shownState }
    function demo(on: bool): string { onedrive.setDemo(on); root.nowMs = Date.now(); return "ok" }
    function chooseFolders(): void { root.open(); Qt.callLater(root.chooseFolders) }
  }

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    // The button keeps its slot, hover and clicks; CloudIcon below draws the icon,
    // larger than a glyph may be here and with the status inside the cloud.
    text: Model.glyph(0xF015F)
    foreground: "transparent"
    useActiveColor: false
    onPressed: function(buttonCode) {
      if (buttonCode === Qt.RightButton) onedrive.refresh()
      else if (buttonCode === Qt.MiddleButton) onedrive.openFolder()
      else root.toggle()
    }
  }

  CloudIcon {
    anchors.centerIn: button
    width: size
    height: size
    // About as tall as the neighbouring icons, which makes the wider cloud ~1.4x their width.
    size: Style.bar.iconSize * 1.4
    status: root.problem && root.syncState !== "notInstalled" ? "error" : root.syncState
    color: root.barIconColor
    fontFamily: root.fontFamily
    scale: button.pressScale
  }

  KeyboardPanel {
    id: panel
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    focusTarget: panel.loadedContent
    contentWidth: panel.fittedContentWidth(Style.space(380))
    contentHeight: panel.fittedContentHeight(panel.loadedContentHeight, Style.space(560))

    content: PanelKeyCatcher {
      id: keyCatcher
      property alias panelFlick: panelFlick
      property alias fileColumn: fileColumn
      property alias picker: picker
      implicitHeight: column.implicitHeight
      anchors.fill: parent
      // While the folder picker is open, the main view's keys are off: they would
      // restart the picker, pause sync or open a hidden file. Esc leaves the picker.
      onMoveRequested: function(dx, dy) { if (!root.picking && dy !== 0) root.moveCursor(dy) }
      onActivateRequested: if (!root.picking && root.cursorActive) onedrive.openFile(onedrive.files[root.fileIndex])
      onCloseRequested: if (root.picking) picker.cancelled(); else root.close()
      onTabRequested: function(direction) { root.switchPanel(direction) }
      onTextKey: function(t) {
        if (root.picking) return
        var k = String(t).toLowerCase()
        if (k === "r") onedrive.refresh()
        else if (k === "p") onedrive.toggleRunning()
        else if (k === "o") onedrive.openFolder()
        else if (k === "s") root.syncNow()
        else if (k === "l") onedrive.showLog()
        else if (k === "f") root.chooseFolders()
      }

      Flickable {
        id: panelFlick
        anchors.fill: parent
        contentWidth: width
        contentHeight: column.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        flickableDirection: Flickable.VerticalFlick
        interactive: contentHeight > height
        ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

        Column {
          id: column
          width: panelFlick.width
          spacing: Style.space(12)

          FolderPicker {
            id: picker
            visible: root.picking
            width: parent.width
            pluginDir: root.pluginDir
            catalog: strings
            commonArgs: onedrive.commonArgs
            foreground: root.foreground
            dim: root.dim
            urgent: root.urgent
            fontFamily: root.fontFamily
            onFinished: function(text) {
              root.picking = false
              if (text !== "") root.say(text, false)
              onedrive.refresh()
            }
            onCancelled: root.picking = false
          }

          Column {
          id: mainView
          visible: !root.picking
          width: parent.width
          spacing: Style.space(12)

          PanelHero {
            id: hero
            width: parent.width
            title: strings.t("title")
            meta: root.statusLine
            detail: root.syncState === "error" && onedrive.lastError !== "" ? onedrive.lastError : root.lastSyncedText
            foreground: root.foreground
            fontFamily: root.fontFamily
            iconOpacity: root.syncState === "paused" ? 0.5 : 1.0
            iconComponent: Component {
              Text {
                textFormat: Text.PlainText
                text: Model.logoGlyph()
                color: root.problem ? root.urgent : root.foreground
                font.family: root.fontFamily
                font.pixelSize: Style.font.display
              }
            }
            trailingControl: Component {
              ToggleSwitch {
                id: powerSwitch
                visible: onedrive.installed && onedrive.canControl
                checked: onedrive.active
                busy: onedrive.busy
                hasCursor: false
                foreground: root.foreground
                onToggled: onedrive.toggleRunning()

                PanelToolTip {
                  visible: powerSwitch.containsMouse
                  text: onedrive.active ? strings.t("pause") : strings.t("resume")
                  fontFamily: root.fontFamily
                }
              }
            }
          }

          Text {
            textFormat: Text.PlainText
            visible: root.message !== ""
            width: parent.width
            text: root.message
            color: root.messageIsError ? root.urgent : root.dim
            font.family: root.fontFamily
            font.pixelSize: Style.font.bodySmall
            wrapMode: Text.WordWrap
          }

          Row {
            spacing: Style.space(8)

            PanelActionButton {
              iconText: String.fromCodePoint(0xF024B)
              tooltipText: strings.t("openFolder") + "  (O)"
              foreground: root.foreground
              fontFamily: root.fontFamily
              bordered: true
              onClicked: onedrive.openFolder()
            }
            PanelActionButton {
              iconText: String.fromCodePoint(0xF0450)
              tooltipText: strings.t("syncNow") + "  (S)"
              foreground: root.foreground
              fontFamily: root.fontFamily
              bordered: true
              visible: onedrive.canControl
              enabled: onedrive.installed && !onedrive.busy
              onClicked: root.syncNow()
            }
            PanelActionButton {
              iconText: String.fromCodePoint(0xF018D)
              tooltipText: strings.t("showLog") + "  (L)"
              foreground: root.foreground
              fontFamily: root.fontFamily
              bordered: true
              onClicked: onedrive.showLog()
            }
            PanelActionButton {
              iconText: String.fromCodePoint(0xF0257)
              tooltipText: strings.t("chooseFolders") + "  (F)"
              foreground: root.foreground
              fontFamily: root.fontFamily
              bordered: true
              visible: onedrive.pickerEnabled && onedrive.canControl
              enabled: onedrive.installed
              onClicked: root.chooseFolders()
            }
          }

          Column {
            width: parent.width
            spacing: Style.spacing.labelGap
            RowLayout {
              width: parent.width
              spacing: Style.space(8)
              visible: onedrive.installed && onedrive.canControl
              Text {
                Layout.fillWidth: true
                textFormat: Text.PlainText
                text: strings.t("startAtLogin")
                color: root.foreground
                opacity: 0.6
                font.family: root.fontFamily
                font.pixelSize: Style.font.bodySmall
              }
              ToggleSwitch {
                id: loginSwitch
                checked: onedrive.startsAtLogin
                busy: onedrive.busy
                hasCursor: false
                cursorRing: false
                foreground: root.foreground
                onToggled: onedrive.setStartAtLogin(!onedrive.startsAtLogin)

                PanelToolTip {
                  visible: loginSwitch.containsMouse
                  text: onedrive.startsAtLogin ? strings.t("startAtLogin.on") : strings.t("startAtLogin.off")
                  fontFamily: root.fontFamily
                }
              }
            }
            Text {
              visible: onedrive.installed && onedrive.canControl && onedrive.loaded && !onedrive.startsAtLogin
              width: parent.width
              textFormat: Text.PlainText
              text: strings.t("startAtLogin.hint")
              color: root.syncState === "paused" ? root.urgent : root.dim
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
              wrapMode: Text.WordWrap
            }
            InfoPair { label: strings.t("folder"); value: root.tildePath(onedrive.syncDir) }
            InfoPair {
              label: strings.t("syncing")
              value: onedrive.syncAll ? strings.t("syncing.all")
                : onedrive.folders.length ? onedrive.folders.join(", ") : "—"
            }
            InfoPair {
              label: strings.t("stored")
              value: strings.tn("storedValue", onedrive.fileCount)
                .arg(Commons.I18n.formatNumber(onedrive.fileCount, 0))
                .arg(Model.sizeText(onedrive.bytes, Commons.I18n.formatNumber))
            }
          }

          PanelSeparator { foreground: root.foreground; visible: root.problemCount > 0 }

          // Files OneDrive won't sync. They stay listed until fixed, unlike the client's
          // pop-ups; clicking one opens its folder so it can be renamed or removed.
          Column {
            width: parent.width
            spacing: Style.space(6)
            visible: root.problemCount > 0

            PanelSectionHeader {
              text: strings.t("problems")
              foreground: root.urgent
              fontFamily: root.fontFamily
            }

            Text {
              width: parent.width
              text: strings.t("problems.hint")
              textFormat: Text.PlainText
              color: root.dim
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
              wrapMode: Text.WordWrap
            }

            Repeater {
              model: onedrive.problems
              ProblemRow {
                required property var modelData
                width: parent.width
                problem: modelData
              }
            }
          }

          PanelSeparator { foreground: root.foreground }

          Column {
            width: parent.width
            spacing: Style.space(10)

            PanelSectionHeader {
              text: strings.t("recentChanges")
              foreground: root.foreground
              fontFamily: root.fontFamily
            }

            Text {
              visible: onedrive.files.length === 0
              width: parent.width
              text: strings.t("noChanges")
              textFormat: Text.PlainText
              color: root.dim
              font.family: root.fontFamily
              font.pixelSize: Style.font.body
              horizontalAlignment: Text.AlignHCenter
              wrapMode: Text.WordWrap
            }

            Column {
              id: fileColumn
              visible: onedrive.files.length > 0
              width: parent.width
              spacing: Style.space(6)

              Repeater {
                model: onedrive.files
                FileRow {
                  required property var modelData
                  required property int index
                  width: fileColumn.width
                  file: modelData
                  rowIndex: index
                }
              }
            }
          }
          }
        }
      }
    }
  }

  component FileRow: CursorSurface {
    id: fileRow
    property var file: null
    property int rowIndex: 0
    readonly property bool openable: file && file.path !== ""

    hasCursor: root.cursorActive && root.fileIndex === rowIndex
    foreground: root.foreground
    implicitHeight: fileContent.implicitHeight + Style.spacing.rowPaddingX

    MouseArea {
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: fileRow.openable ? Qt.PointingHandCursor : Qt.ArrowCursor
      onEntered: { root.cursorActive = true; root.fileIndex = fileRow.rowIndex }
      onClicked: onedrive.openFile(fileRow.file)
    }

    RowLayout {
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      anchors.leftMargin: Style.space(10)
      anchors.rightMargin: Style.space(10)
      spacing: Style.space(8)

      Text {
        textFormat: Text.PlainText
        text: Model.fileGlyph(fileRow.file ? fileRow.file.name : "")
        color: fileRow.file && fileRow.file.failed ? root.urgent : root.foreground
        font.family: root.fontFamily
        font.pixelSize: Style.font.icon
        Layout.alignment: Qt.AlignVCenter
      }

      ColumnLayout {
        id: fileContent
        Layout.fillWidth: true
        spacing: Style.space(1)

        Text {
          textFormat: Text.PlainText
          Layout.fillWidth: true
          text: fileRow.file ? fileRow.file.name : ""
          color: root.foreground
          opacity: fileRow.openable ? 1 : 0.6
          font.family: root.fontFamily
          font.pixelSize: Style.font.body
          elide: Text.ElideMiddle
        }

        Text {
          textFormat: Text.PlainText
          Layout.fillWidth: true
          text: !fileRow.file ? "" : [
            strings.t(Model.kindKey(fileRow.file.kind, fileRow.file.failed)),
            Model.relativeTime(fileRow.file.time, root.nowMs, root.timeText),
            fileRow.openable || fileRow.file.kind.indexOf("deleted") === 0 ? fileRow.file.folder : strings.t("removed")
          ].filter(function(x) { return x !== "" }).join(" · ")
          color: fileRow.file && fileRow.file.failed ? root.urgent : root.dim
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
          elide: Text.ElideRight
        }
      }
    }
  }

  component ProblemRow: CursorSurface {
    id: problemRow
    property var problem: null

    hasCursor: problemMouse.containsMouse
    foreground: root.foreground
    implicitHeight: problemContent.implicitHeight + Style.spacing.rowPaddingX

    MouseArea {
      id: problemMouse
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: onedrive.openProblem(problemRow.problem)
    }

    PanelToolTip {
      visible: problemMouse.containsMouse
      text: strings.t("problems.open")
      fontFamily: root.fontFamily
    }

    RowLayout {
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      anchors.leftMargin: Style.space(10)
      anchors.rightMargin: Style.space(10)
      spacing: Style.space(8)

      Text {
        textFormat: Text.PlainText
        text: Model.glyph(0xF0026) // alert
        color: root.urgent
        font.family: root.fontFamily
        font.pixelSize: Style.font.icon
        Layout.alignment: Qt.AlignVCenter
      }

      ColumnLayout {
        id: problemContent
        Layout.fillWidth: true
        spacing: Style.space(1)

        Text {
          textFormat: Text.PlainText
          Layout.fillWidth: true
          text: problemRow.problem ? problemRow.problem.name : ""
          color: root.foreground
          font.family: root.fontFamily
          font.pixelSize: Style.font.body
          elide: Text.ElideMiddle
        }

        Text {
          textFormat: Text.PlainText
          Layout.fillWidth: true
          text: !problemRow.problem ? "" : strings.t(Model.problemKey(problemRow.problem.reason))
          color: root.urgent
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
          wrapMode: Text.WordWrap
        }

        Text {
          textFormat: Text.PlainText
          Layout.fillWidth: true
          text: !problemRow.problem ? "" : [
            problemRow.problem.folder !== "" ? problemRow.problem.folder : strings.t("title"),
            Model.relativeTime(problemRow.problem.time, root.nowMs, root.timeText)
          ].filter(function(x) { return x !== "" }).join(" · ")
          color: root.dim
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
          elide: Text.ElideMiddle
        }
      }
    }
  }

  component InfoPair: RowLayout {
    // Labels stay on the first line when a long value wraps.
    property string label: ""
    property string value: ""
    width: parent.width
    spacing: Style.space(8)

    Text {
      textFormat: Text.PlainText
      text: label
      color: root.foreground
      opacity: 0.6
      font.family: root.fontFamily
      font.pixelSize: Style.font.bodySmall
    }
    Text {
      textFormat: Text.PlainText
      Layout.fillWidth: true
      horizontalAlignment: Text.AlignRight
      text: value
      color: root.foreground
      font.family: root.fontFamily
      font.pixelSize: Style.font.bodySmall
      wrapMode: Text.WordWrap
    }
  }
}
