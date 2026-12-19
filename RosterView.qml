import QtQuick
import QtQuick.Layouts
import qs.Commons
import qs.Ui
import "FantasyModel.js" as Model

// Daily NBA Roster view with date navigation and action-bound 2-click lineup slot moves.
Item {
  id: root

  required property var strings
  property var roster: null
  property var rosterPositions: []
  property string activeDate: Model.todayIso()
  property bool canEdit: false
  property bool loading: false
  property bool busyMove: false

  property color fg: "#e8edf6"
  property color muted: "#7c89a1"
  property color accent: "#22d3ee"
  property color okCol: "#34d399"
  property color warnCol: "#fbbf24"
  property color critCol: "#f87171"
  property color cardBg: Qt.rgba(1, 1, 1, 0.04)
  property color cardBorder: Qt.rgba(1, 1, 1, 0.11)

  signal dateRequested(string isoDate)
  signal moveConfirmed(string isoDate, string playerKey, string playerName, string targetSlot)

  // Expanded player key showing eligible slot pills
  property string editingPlayerKey: ""
  // Action-bound pending confirmation { playerKey, playerName, date, fromSlot, toSlot }
  property var pendingMove: null

  onActiveDateChanged: {
    editingPlayerKey = ""
    pendingMove = null
  }
  onRosterChanged: {
    editingPlayerKey = ""
    pendingMove = null
  }

  readonly property var sortedPlayers: roster ? Model.sortRosterPlayers(roster.players) : []
  readonly property bool isToday: activeDate === Model.todayIso()

  implicitHeight: mainCol.implicitHeight

  function _t(key) {
    return root.strings ? root.strings.t(key) : ""
  }

  function _slotColor(slot) {
    var s = String(slot || "").toUpperCase()
    if (s === "IL" || s === "IL+") return root.critCol
    if (s === "BN") return root.muted
    return root.accent
  }

  function _injuryColor(st) {
    var s = String(st || "").toUpperCase()
    if (s === "INJ" || s === "O" || s === "OUT" || s === "SUSP") return root.critCol
    return root.warnCol
  }

  Column {
    id: mainCol
    width: parent.width
    spacing: Style.space(6)

    // Header: Date navigator + Edit hint
    RowLayout {
      width: parent.width
      spacing: Style.space(6)

      Row {
        spacing: Style.space(3)
        Button {
          text: ""
          iconText: "󰅁"
          iconSize: Style.font.caption
          bordered: true
          horizontalPadding: Style.space(5)
          verticalPadding: Style.space(2)
          enabled: !root.loading
          foreground: root.muted
          accent: root.accent
          onClicked: root.dateRequested(Model.shiftIsoDate(root.activeDate, -1))
        }
        Rectangle {
          radius: Style.space(4)
          color: root.cardBg
          border.width: Style.spacing.hairline
          border.color: root.cardBorder
          implicitWidth: dtLbl.implicitWidth + Style.space(12)
          implicitHeight: Style.space(22)
          PlainText {
            id: dtLbl
            anchors.centerIn: parent
            text: Model.formatRosterDateLabel(root.activeDate)
            color: root.fg
            font.family: Style.font.family
            font.pixelSize: Math.max(9, Style.font.caption - 1)
            font.bold: true
          }
        }
        Button {
          text: ""
          iconText: "󰅂"
          iconSize: Style.font.caption
          bordered: true
          horizontalPadding: Style.space(5)
          verticalPadding: Style.space(2)
          enabled: !root.loading
          foreground: root.muted
          accent: root.accent
          onClicked: root.dateRequested(Model.shiftIsoDate(root.activeDate, 1))
        }
        Button {
          visible: !root.isToday
          text: root._t("roster.today")
          fontSize: Math.max(8, Style.font.caption - 2)
          bordered: true
          horizontalPadding: Style.space(6)
          verticalPadding: Style.space(2)
          foreground: root.accent
          accent: root.accent
          onClicked: root.dateRequested(Model.todayIso())
        }
      }

      Item { Layout.fillWidth: true }

      PlainText {
        text: root.canEdit ? root._t("roster.clickSlotHint") : root._t("roster.readOnlyHint")
        color: Qt.rgba(root.muted.r, root.muted.g, root.muted.b, 0.85)
        font.family: Style.font.family
        font.pixelSize: Math.max(8, Style.font.caption - 2)
      }
    }

    // Action-bound 2-click Move Confirmation Banner
    Rectangle {
      visible: Boolean(root.pendingMove) && root.canEdit
      width: parent.width
      implicitHeight: confRow.implicitHeight + Style.space(12)
      radius: Style.space(5)
      color: Qt.rgba(root.accent.r, root.accent.g, root.accent.b, 0.14)
      border.width: Style.spacing.hairline
      border.color: root.accent

      RowLayout {
        id: confRow
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        anchors.margins: Style.space(7)
        spacing: Style.space(6)

        PlainText {
          Layout.fillWidth: true
          wrapMode: Text.WordWrap
          text: {
            var m = root.pendingMove
            if (!m) return ""
            return root._t("roster.confirmMove")
              .arg(m.playerName)
              .arg(m.fromSlot)
              .arg(m.toSlot)
              .arg(m.date)
          }
          color: root.fg
          font.family: Style.font.family
          font.pixelSize: Math.max(9, Style.font.caption - 1)
          font.bold: true
        }

        Button {
          text: root._t("action.confirm")
          fontSize: Math.max(8, Style.font.caption - 2)
          bordered: true
          horizontalPadding: Style.space(8)
          verticalPadding: Style.space(2)
          foreground: root.okCol
          accent: root.okCol
          enabled: !root.busyMove
          onClicked: {
            var m = root.pendingMove
            if (m) {
              root.pendingMove = null
              root.editingPlayerKey = ""
              root.moveConfirmed(m.date, m.playerKey, m.playerName, m.toSlot)
            }
          }
        }
        Button {
          text: root._t("action.cancel")
          fontSize: Math.max(8, Style.font.caption - 2)
          bordered: true
          horizontalPadding: Style.space(6)
          verticalPadding: Style.space(2)
          foreground: root.muted
          accent: root.accent
          onClicked: root.pendingMove = null
        }
      }
    }

    // Empty / Loading card
    Rectangle {
      visible: root.sortedPlayers.length === 0
      width: parent.width
      implicitHeight: Style.space(56)
      radius: Style.space(5)
      color: root.cardBg
      border.width: Style.spacing.hairline
      border.color: root.cardBorder
      PlainText {
        anchors.centerIn: parent
        text: root.loading ? root._t("status.loading") : root._t("roster.empty")
        color: root.muted
        font.family: Style.font.family
        font.pixelSize: Style.font.caption
      }
    }

    // Roster Table
    Rectangle {
      visible: root.sortedPlayers.length > 0
      width: parent.width
      implicitHeight: rosTableCol.implicitHeight + Style.space(10)
      radius: Style.space(5)
      color: root.cardBg
      border.width: Style.spacing.hairline
      border.color: root.cardBorder

      Column {
        id: rosTableCol
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.margins: Style.space(5)
        spacing: Style.space(3)

        // Column header
        Rectangle {
          width: parent.width
          implicitHeight: Style.space(20)
          radius: Style.space(3)
          color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.06)

          RowLayout {
            anchors.fill: parent
            anchors.leftMargin: Style.space(6)
            anchors.rightMargin: Style.space(6)
            spacing: Style.space(6)
            PlainText { Layout.preferredWidth: Style.space(38); horizontalAlignment: Text.AlignHCenter; text: root._t("roster.colSlot"); color: root.muted; font.family: Style.font.family; font.pixelSize: Math.max(8, Style.font.caption - 2); font.bold: true }
            PlainText { Layout.fillWidth: true; text: root._t("roster.colPlayer"); color: root.muted; font.family: Style.font.family; font.pixelSize: Math.max(8, Style.font.caption - 2); font.bold: true }
            PlainText { Layout.preferredWidth: Style.space(62); horizontalAlignment: Text.AlignRight; text: root._t("roster.colPos"); color: root.muted; font.family: Style.font.family; font.pixelSize: Math.max(8, Style.font.caption - 2); font.bold: true }
            PlainText { Layout.preferredWidth: Style.space(38); horizontalAlignment: Text.AlignRight; text: root._t("roster.colOwn"); color: root.muted; font.family: Style.font.family; font.pixelSize: Math.max(8, Style.font.caption - 2); font.bold: true }
          }
        }

        // Scrollable player rows
        Flickable {
          width: parent.width
          height: Math.min(Style.space(386), playersCol.implicitHeight)
          contentWidth: width
          contentHeight: playersCol.implicitHeight
          clip: true
          boundsBehavior: Flickable.StopAtBounds

          Column {
            id: playersCol
            width: parent.width
            spacing: 2

            Repeater {
              model: root.sortedPlayers
              delegate: Column {
                id: pItem
                required property var modelData
                required property int index
                readonly property string playerKey: String(modelData.player_key || "")
                readonly property string playerName: String(modelData.name || "")
                readonly property string slot: String(modelData.selected_position || "BN")
                readonly property bool isBench: Model.isBenchSlot(slot)
                readonly property bool isFirstBench: isBench && index > 0 && !Model.isBenchSlot(root.sortedPlayers[index - 1].selected_position)
                readonly property bool isEditing: root.canEdit && root.editingPlayerKey === String(modelData.player_key || "")
                readonly property var targets: isEditing ? Model.eligibleTargetSlots(modelData, root.rosterPositions) : []
                readonly property bool hasInjury: Model.isInjuryStatus(modelData.status)
                width: playersCol.width
                spacing: Style.space(3)

                // Bench separator line
                RowLayout {
                  visible: isFirstBench
                  width: parent.width
                  spacing: Style.space(6)
                  Rectangle { Layout.fillWidth: true; height: Style.spacing.hairline; color: Qt.rgba(root.muted.r, root.muted.g, root.muted.b, 0.35); Layout.alignment: Qt.AlignVCenter }
                  PlainText { text: root._t("roster.benchDivider"); color: root.muted; font.family: Style.font.family; font.pixelSize: Math.max(7, Style.font.caption - 3); font.bold: true }
                  Rectangle { Layout.fillWidth: true; height: Style.spacing.hairline; color: Qt.rgba(root.muted.r, root.muted.g, root.muted.b, 0.35); Layout.alignment: Qt.AlignVCenter }
                }

                Rectangle {
                  width: parent.width
                  implicitHeight: pRowCol.implicitHeight + Style.space(8)
                  radius: Style.space(3)
                  color: isEditing
                    ? Qt.rgba(root.accent.r, root.accent.g, root.accent.b, 0.10)
                    : (index % 2 === 1 ? Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.025) : "transparent")
                  border.width: isEditing ? Style.spacing.hairline : 0
                  border.color: isEditing ? Qt.rgba(root.accent.r, root.accent.g, root.accent.b, 0.50) : "transparent"

                  Column {
                    id: pRowCol
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: Style.space(4)
                    spacing: Style.space(5)

                    RowLayout {
                      width: parent.width
                      spacing: Style.space(6)

                      // Interactive slot pill
                      Rectangle {
                        Layout.preferredWidth: Style.space(38)
                        Layout.preferredHeight: Style.space(20)
                        radius: Style.space(3)
                        color: {
                          var c = root._slotColor(slot)
                          return Qt.rgba(c.r, c.g, c.b, isEditing ? 0.28 : 0.15)
                        }
                        border.width: Style.spacing.hairline
                        border.color: {
                          var c = root._slotColor(slot)
                          return Qt.rgba(c.r, c.g, c.b, root.canEdit ? 0.65 : 0.35)
                        }
                        PlainText {
                          anchors.centerIn: parent
                          text: slot
                          color: root._slotColor(slot)
                          font.family: Style.font.family
                          font.pixelSize: Math.max(8, Style.font.caption - 2)
                          font.bold: true
                        }
                        MouseArea {
                          anchors.fill: parent
                          enabled: root.canEdit && !root.busyMove
                          cursorShape: root.canEdit ? Qt.PointingHandCursor : Qt.ArrowCursor
                          onClicked: {
                            var pk = String(modelData.player_key || "")
                            root.editingPlayerKey = (root.editingPlayerKey === pk) ? "" : pk
                          }
                        }
                      }

                      // Player name + NBA team + Injury tag
                      RowLayout {
                        Layout.fillWidth: true
                        spacing: Style.space(5)

                        PlainText {
                          Layout.maximumWidth: Style.space(220)
                          elide: Text.ElideRight
                          text: String(modelData.name || "")
                          color: isBench ? Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.80) : root.fg
                          font.family: Style.font.family
                          font.pixelSize: Style.font.caption
                          font.bold: !isBench
                          Layout.alignment: Qt.AlignVCenter
                        }
                        PlainText {
                          visible: Boolean(modelData.nba_team)
                          text: String(modelData.nba_team || "")
                          color: root.muted
                          font.family: Style.font.family
                          font.pixelSize: Math.max(8, Style.font.caption - 2)
                          Layout.alignment: Qt.AlignVCenter
                        }
                        Rectangle {
                          visible: hasInjury
                          radius: Style.space(2)
                          implicitWidth: injTxt.implicitWidth + Style.space(6)
                          implicitHeight: Style.space(14)
                          color: {
                            var c = root._injuryColor(modelData.status)
                            return Qt.rgba(c.r, c.g, c.b, 0.20)
                          }
                          PlainText {
                            id: injTxt
                            anchors.centerIn: parent
                            text: String(modelData.status || "")
                            color: root._injuryColor(modelData.status)
                            font.family: Style.font.family
                            font.pixelSize: Math.max(7, Style.font.caption - 3)
                            font.bold: true
                          }
                        }
                        Item { Layout.fillWidth: true }
                      }

                      PlainText {
                        Layout.preferredWidth: Style.space(62)
                        horizontalAlignment: Text.AlignRight
                        elide: Text.ElideRight
                        text: String(modelData.display_position || "")
                        color: root.muted
                        font.family: Style.font.family
                        font.pixelSize: Math.max(8, Style.font.caption - 2)
                      }

                      PlainText {
                        Layout.preferredWidth: Style.space(38)
                        horizontalAlignment: Text.AlignRight
                        text: modelData.percent_owned !== undefined && modelData.percent_owned !== null
                          ? (String(modelData.percent_owned) + "%")
                          : "-"
                        color: root.muted
                        font.family: Style.font.family
                        font.pixelSize: Math.max(8, Style.font.caption - 2)
                      }
                    }

                    // Inline target slot chooser
                    Flow {
                      visible: isEditing && targets.length > 0
                      width: parent.width
                      spacing: Style.space(4)

                      PlainText {
                        text: root._t("roster.moveTo")
                        color: root.muted
                        font.family: Style.font.family
                        font.pixelSize: Math.max(8, Style.font.caption - 2)
                        height: Style.space(20)
                        verticalAlignment: Text.AlignVCenter
                      }

                      Repeater {
                        model: targets
                        delegate: Rectangle {
                          required property string modelData
                          readonly property string destSlot: modelData
                          radius: Style.space(3)
                          color: Qt.rgba(root.accent.r, root.accent.g, root.accent.b, 0.14)
                          border.width: Style.spacing.hairline
                          border.color: Qt.rgba(root.accent.r, root.accent.g, root.accent.b, 0.55)
                          implicitWidth: dstLbl.implicitWidth + Style.space(12)
                          implicitHeight: Style.space(20)

                          PlainText {
                            id: dstLbl
                            anchors.centerIn: parent
                            text: destSlot
                            color: root.fg
                            font.family: Style.font.family
                            font.pixelSize: Math.max(8, Style.font.caption - 2)
                            font.bold: true
                          }
                          MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                              root.pendingMove = {
                                playerKey: pItem.playerKey,
                                playerName: pItem.playerName,
                                date: root.activeDate,
                                fromSlot: pItem.slot,
                                toSlot: destSlot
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
  }
}
