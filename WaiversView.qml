import QtQuick
import QtQuick.Layouts
import qs.Commons
import qs.Ui
import "FantasyModel.js" as Model

// Free Agents / Waivers browser (with guarded Add/Drop) + Recent League Transactions wire.
Item {
  id: root

  required property var strings
  property var freeAgents: []
  property var transactions: []
  property var rosterPlayers: []
  property bool usesFaab: false
  property bool canEdit: false
  property bool loadingPlayers: false
  property bool busyTx: false

  property color fg: "#e8edf6"
  property color muted: "#7c89a1"
  property color accent: "#22d3ee"
  property color okCol: "#34d399"
  property color warnCol: "#fbbf24"
  property color critCol: "#f87171"
  property color cardBg: Qt.rgba(1, 1, 1, 0.04)
  property color cardBorder: Qt.rgba(1, 1, 1, 0.11)

  signal searchRequested(string status, string position, string query)
  signal addDropConfirmed(string addKey, string dropKey, string faabBid, string addName)

  property string subTab: "fa" // "fa" | "tx"
  property string statusFilter: "FA" // "FA" | "W" | "A"
  property string posFilter: "All"
  property var pendingAddPlayer: null
  property string selectedDropKey: ""
  property string faabInput: ""

  readonly property var faList: Model.toArray(freeAgents)
  readonly property var txList: Model.toArray(transactions)
  readonly property var dropCandidates: Model.sortRosterPlayers(rosterPlayers).reverse()

  implicitHeight: mainCol.implicitHeight

  function _t(key) {
    return root.strings ? root.strings.t(key) : ""
  }

  function _triggerSearch() {
    root.pendingAddPlayer = null
    root.searchRequested(root.statusFilter, root.posFilter === "All" ? "" : root.posFilter, searchField.text.trim())
  }

  Column {
    id: mainCol
    width: parent.width
    spacing: Style.space(6)

    // Sub-tab switcher: Free Agents | Transactions
    RowLayout {
      width: parent.width
      spacing: Style.space(6)

      Row {
        spacing: Style.space(4)
        Repeater {
          model: [
            { id: "fa", label: root._t("waivers.tabFa") },
            { id: "tx", label: root._t("waivers.tabTx") }
          ]
          delegate: Rectangle {
            required property var modelData
            readonly property bool active: root.subTab === modelData.id
            radius: Style.space(4)
            color: active ? Qt.rgba(root.accent.r, root.accent.g, root.accent.b, 0.20) : root.cardBg
            border.width: Style.spacing.hairline
            border.color: active ? root.accent : root.cardBorder
            implicitWidth: stLbl.implicitWidth + Style.space(14)
            implicitHeight: Style.space(22)

            PlainText {
              id: stLbl
              anchors.centerIn: parent
              text: modelData.label
              color: active ? root.fg : root.muted
              font.family: Style.font.family
              font.pixelSize: Math.max(9, Style.font.caption - 1)
              font.bold: active
            }
            MouseArea {
              anchors.fill: parent
              cursorShape: Qt.PointingHandCursor
              onClicked: root.subTab = modelData.id
            }
          }
        }
      }

      Item { Layout.fillWidth: true }

      // Status filter pills when browsing Free Agents
      Row {
        visible: root.subTab === "fa"
        spacing: Style.space(3)
        Repeater {
          model: [
            { id: "FA", label: "FA" },
            { id: "W", label: root._t("waivers.statusW") },
            { id: "A", label: root._t("waivers.statusAll") }
          ]
          delegate: Rectangle {
            required property var modelData
            readonly property bool active: root.statusFilter === modelData.id
            radius: Style.space(3)
            color: active ? Qt.rgba(root.accent.r, root.accent.g, root.accent.b, 0.18) : "transparent"
            border.width: Style.spacing.hairline
            border.color: active ? root.accent : root.cardBorder
            implicitWidth: sfTxt.implicitWidth + Style.space(10)
            implicitHeight: Style.space(20)
            PlainText {
              id: sfTxt
              anchors.centerIn: parent
              text: modelData.label
              color: active ? root.accent : root.muted
              font.family: Style.font.family
              font.pixelSize: Math.max(8, Style.font.caption - 2)
              font.bold: active
            }
            MouseArea {
              anchors.fill: parent
              cursorShape: Qt.PointingHandCursor
              onClicked: {
                root.statusFilter = modelData.id
                root._triggerSearch()
              }
            }
          }
        }
      }
    }

    // ==================== SUB-TAB 1: FREE AGENTS / WAIVERS ====================
    Column {
      visible: root.subTab === "fa"
      width: parent.width
      spacing: Style.space(6)

      // Position pills + search box
      RowLayout {
        width: parent.width
        spacing: Style.space(4)

        Row {
          spacing: Style.space(3)
          Repeater {
            model: Model.POSITION_FILTERS
            delegate: Rectangle {
              required property string modelData
              readonly property bool active: root.posFilter === modelData
              radius: Style.space(3)
              color: active ? Qt.rgba(root.accent.r, root.accent.g, root.accent.b, 0.18) : root.cardBg
              border.width: Style.spacing.hairline
              border.color: active ? root.accent : root.cardBorder
              implicitWidth: pfTxt.implicitWidth + Style.space(10)
              implicitHeight: Style.space(22)
              PlainText {
                id: pfTxt
                anchors.centerIn: parent
                text: modelData
                color: active ? root.fg : root.muted
                font.family: Style.font.family
                font.pixelSize: Math.max(8, Style.font.caption - 2)
                font.bold: active
              }
              MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                  root.posFilter = modelData
                  root._triggerSearch()
                }
              }
            }
          }
        }

        Rectangle {
          Layout.fillWidth: true
          implicitHeight: Style.space(24)
          radius: Style.space(4)
          color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.05)
          border.width: Style.spacing.hairline
          border.color: searchField.activeFocus ? root.accent : root.cardBorder

          RowLayout {
            anchors.fill: parent
            anchors.leftMargin: Style.space(6)
            anchors.rightMargin: Style.space(4)
            spacing: Style.space(4)
            PlainText { text: "󰍉"; color: root.muted; font.family: Style.font.family; font.pixelSize: Style.font.caption }
            TextInput {
              id: searchField
              Layout.fillWidth: true
              color: root.fg
              selectionColor: Qt.rgba(root.accent.r, root.accent.g, root.accent.b, 0.35)
              font.family: Style.font.family
              font.pixelSize: Math.max(9, Style.font.caption - 1)
              clip: true
              onAccepted: root._triggerSearch()
              PlainText {
                visible: !searchField.text
                anchors.verticalCenter: parent.verticalCenter
                text: root._t("waivers.searchPlaceholder")
                color: Qt.rgba(root.muted.r, root.muted.g, root.muted.b, 0.65)
                font.family: Style.font.family
                font.pixelSize: Math.max(9, Style.font.caption - 1)
              }
            }
          }
        }

        Button {
          text: root._t("action.search")
          fontSize: Math.max(8, Style.font.caption - 2)
          bordered: true
          horizontalPadding: Style.space(7)
          verticalPadding: Style.space(2)
          foreground: root.accent
          accent: root.accent
          enabled: !root.loadingPlayers
          onClicked: root._triggerSearch()
        }
      }

      // Guarded Add / Drop Confirmation Panel
      Rectangle {
        visible: Boolean(root.pendingAddPlayer) && root.canEdit
        width: parent.width
        implicitHeight: addCol.implicitHeight + Style.space(14)
        radius: Style.space(5)
        color: Qt.rgba(root.accent.r, root.accent.g, root.accent.b, 0.12)
        border.width: Style.spacing.hairline
        border.color: root.accent

        Column {
          id: addCol
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.top: parent.top
          anchors.margins: Style.space(7)
          spacing: Style.space(5)

          PlainText {
            text: root.pendingAddPlayer
              ? root._t("waivers.confirmAddTitle").arg(String(root.pendingAddPlayer.name || ""))
              : ""
            color: root.fg
            font.family: Style.font.family
            font.pixelSize: Style.font.caption
            font.bold: true
          }

          // Optional drop-player selector pills
          Flow {
            width: parent.width
            spacing: Style.space(4)
            PlainText {
              text: root._t("waivers.dropOptional")
              color: root.muted
              font.family: Style.font.family
              font.pixelSize: Math.max(8, Style.font.caption - 2)
              height: Style.space(18)
              verticalAlignment: Text.AlignVCenter
            }
            Rectangle {
              radius: Style.space(3)
              color: root.selectedDropKey === "" ? Qt.rgba(root.accent.r, root.accent.g, root.accent.b, 0.22) : root.cardBg
              border.width: Style.spacing.hairline
              border.color: root.selectedDropKey === "" ? root.accent : root.cardBorder
              implicitWidth: noDrp.implicitWidth + Style.space(10)
              implicitHeight: Style.space(18)
              PlainText { id: noDrp; anchors.centerIn: parent; text: root._t("waivers.dropNone"); color: root.fg; font.family: Style.font.family; font.pixelSize: Math.max(8, Style.font.caption - 2) }
              MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.selectedDropKey = "" }
            }
            Repeater {
              model: root.dropCandidates.slice(0, 6)
              delegate: Rectangle {
                required property var modelData
                readonly property bool picked: root.selectedDropKey === String(modelData.player_key || "")
                radius: Style.space(3)
                color: picked ? Qt.rgba(root.critCol.r, root.critCol.g, root.critCol.b, 0.22) : root.cardBg
                border.width: Style.spacing.hairline
                border.color: picked ? root.critCol : root.cardBorder
                implicitWidth: drpTxt.implicitWidth + Style.space(10)
                implicitHeight: Style.space(18)
                PlainText { id: drpTxt; anchors.centerIn: parent; text: String(modelData.name || ""); color: picked ? root.critCol : root.muted; font.family: Style.font.family; font.pixelSize: Math.max(8, Style.font.caption - 2) }
                MouseArea {
                  anchors.fill: parent
                  cursorShape: Qt.PointingHandCursor
                  onClicked: root.selectedDropKey = picked ? "" : String(modelData.player_key || "")
                }
              }
            }
          }

          RowLayout {
            width: parent.width
            spacing: Style.space(6)
            PlainText { visible: root.usesFaab; text: "FAAB $:"; color: root.muted; font.family: Style.font.family; font.pixelSize: Math.max(8, Style.font.caption - 2) }
            Rectangle {
              visible: root.usesFaab
              implicitWidth: Style.space(52)
              implicitHeight: Style.space(22)
              radius: Style.space(3)
              color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.06)
              border.width: Style.spacing.hairline
              border.color: faabField.activeFocus ? root.accent : root.cardBorder
              TextInput {
                id: faabField
                anchors.fill: parent
                anchors.margins: Style.space(4)
                text: root.faabInput
                onTextChanged: root.faabInput = text.replace(/[^0-9]/g, "")
                color: root.fg
                font.family: Style.font.family
                font.pixelSize: Math.max(9, Style.font.caption - 1)
              }
            }
            Item { Layout.fillWidth: true }
            Button {
              text: root._t("action.confirm")
              fontSize: Math.max(8, Style.font.caption - 2)
              bordered: true
              horizontalPadding: Style.space(8)
              verticalPadding: Style.space(2)
              foreground: root.okCol
              accent: root.okCol
              enabled: !root.busyTx
              onClicked: {
                var p = root.pendingAddPlayer
                if (p) {
                  root.pendingAddPlayer = null
                  root.addDropConfirmed(String(p.player_key || ""), root.selectedDropKey, root.faabInput, String(p.name || ""))
                  root.selectedDropKey = ""
                  root.faabInput = ""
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
              onClicked: {
                root.pendingAddPlayer = null
                root.selectedDropKey = ""
              }
            }
          }
        }
      }

      // Free Agents list
      Rectangle {
        visible: root.faList.length === 0
        width: parent.width
        implicitHeight: Style.space(54)
        radius: Style.space(5)
        color: root.cardBg
        border.width: Style.spacing.hairline
        border.color: root.cardBorder
        PlainText {
          anchors.centerIn: parent
          text: root.loadingPlayers ? root._t("status.loading") : root._t("waivers.emptyFa")
          color: root.muted
          font.family: Style.font.family
          font.pixelSize: Style.font.caption
        }
      }

      Flickable {
        visible: root.faList.length > 0
        width: parent.width
        height: Math.min(Style.space(340), faCol.implicitHeight)
        contentWidth: width
        contentHeight: faCol.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds

        Column {
          id: faCol
          width: parent.width
          spacing: Style.space(4)

          Repeater {
            model: root.faList
            delegate: Rectangle {
              required property var modelData
              readonly property bool hasInj: Model.isInjuryStatus(modelData.status)
              width: faCol.width
              implicitHeight: Style.space(30)
              radius: Style.space(4)
              color: root.cardBg
              border.width: Style.spacing.hairline
              border.color: root.cardBorder

              RowLayout {
                anchors.fill: parent
                anchors.leftMargin: Style.space(8)
                anchors.rightMargin: Style.space(7)
                spacing: Style.space(6)

                PlainText {
                  Layout.fillWidth: true
                  elide: Text.ElideRight
                  text: String(modelData.name || "")
                  color: root.fg
                  font.family: Style.font.family
                  font.pixelSize: Style.font.caption
                  font.bold: true
                }
                PlainText {
                  text: String(modelData.nba_team || "")
                  color: root.muted
                  font.family: Style.font.family
                  font.pixelSize: Math.max(8, Style.font.caption - 2)
                }
                Rectangle {
                  visible: hasInj
                  radius: Style.space(2)
                  implicitWidth: faInj.implicitWidth + Style.space(6)
                  implicitHeight: Style.space(14)
                  color: Qt.rgba(root.warnCol.r, root.warnCol.g, root.warnCol.b, 0.20)
                  PlainText { id: faInj; anchors.centerIn: parent; text: String(modelData.status || ""); color: root.warnCol; font.family: Style.font.family; font.pixelSize: Math.max(7, Style.font.caption - 3); font.bold: true }
                }
                PlainText {
                  Layout.preferredWidth: Style.space(52)
                  horizontalAlignment: Text.AlignRight
                  elide: Text.ElideRight
                  text: String(modelData.display_position || "")
                  color: root.muted
                  font.family: Style.font.family
                  font.pixelSize: Math.max(8, Style.font.caption - 2)
                }
                PlainText {
                  Layout.preferredWidth: Style.space(40)
                  horizontalAlignment: Text.AlignRight
                  text: (modelData.percent_owned !== undefined && modelData.percent_owned !== null) ? (String(modelData.percent_owned) + "%") : "-"
                  color: root.accent
                  font.family: Style.font.family
                  font.pixelSize: Math.max(8, Style.font.caption - 2)
                  font.bold: true
                }
                Button {
                  visible: root.canEdit
                  text: root._t("action.add")
                  fontSize: Math.max(8, Style.font.caption - 2)
                  bordered: true
                  horizontalPadding: Style.space(7)
                  verticalPadding: Style.space(2)
                  foreground: root.okCol
                  accent: root.okCol
                  enabled: !root.busyTx
                  onClicked: {
                    root.pendingAddPlayer = modelData
                    root.selectedDropKey = ""
                    root.faabInput = ""
                  }
                }
              }
            }
          }
        }
      }
    }

    // ==================== SUB-TAB 2: RECENT TRANSACTIONS ====================
    Column {
      visible: root.subTab === "tx"
      width: parent.width
      spacing: Style.space(4)

      Rectangle {
        visible: root.txList.length === 0
        width: parent.width
        implicitHeight: Style.space(54)
        radius: Style.space(5)
        color: root.cardBg
        border.width: Style.spacing.hairline
        border.color: root.cardBorder
        PlainText {
          anchors.centerIn: parent
          text: root._t("waivers.emptyTx")
          color: root.muted
          font.family: Style.font.family
          font.pixelSize: Style.font.caption
        }
      }

      Flickable {
        visible: root.txList.length > 0
        width: parent.width
        height: Math.min(Style.space(376), txCol.implicitHeight)
        contentWidth: width
        contentHeight: txCol.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds

        Column {
          id: txCol
          width: parent.width
          spacing: Style.space(5)

          Repeater {
            model: root.txList
            delegate: Rectangle {
              required property var modelData
              readonly property var txPlayers: Model.toArray(modelData.players)
              width: txCol.width
              implicitHeight: txInner.implicitHeight + Style.space(12)
              radius: Style.space(4)
              color: root.cardBg
              border.width: Style.spacing.hairline
              border.color: root.cardBorder

              Column {
                id: txInner
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: Style.space(6)
                spacing: Style.space(3)

                RowLayout {
                  width: parent.width
                  PlainText {
                    text: String(modelData.type || "move").toUpperCase()
                    color: root.accent
                    font.family: Style.font.family
                    font.pixelSize: Math.max(8, Style.font.caption - 2)
                    font.bold: true
                  }
                  Item { Layout.fillWidth: true }
                  PlainText {
                    text: String(modelData.timestamp || "")
                    color: root.muted
                    font.family: Style.font.family
                    font.pixelSize: Math.max(8, Style.font.caption - 2)
                  }
                }

                Repeater {
                  model: txPlayers
                  delegate: RowLayout {
                    required property var modelData
                    readonly property bool isAdd: String(modelData.type || "") === "add"
                    readonly property bool isDrop: String(modelData.type || "") === "drop"
                    width: txInner.width
                    spacing: Style.space(5)

                    PlainText {
                      text: isAdd ? "+" : (isDrop ? "−" : "⇄")
                      color: isAdd ? root.okCol : (isDrop ? root.critCol : root.warnCol)
                      font.family: Style.font.family
                      font.pixelSize: Style.font.caption
                      font.bold: true
                    }
                    PlainText {
                      text: String(modelData.name || "")
                      color: root.fg
                      font.family: Style.font.family
                      font.pixelSize: Math.max(9, Style.font.caption - 1)
                      font.bold: true
                    }
                    PlainText {
                      visible: Boolean(modelData.nba_team)
                      text: String(modelData.nba_team || "")
                      color: root.muted
                      font.family: Style.font.family
                      font.pixelSize: Math.max(8, Style.font.caption - 2)
                    }
                    Item { Layout.fillWidth: true }
                    PlainText {
                      elide: Text.ElideRight
                      Layout.maximumWidth: Style.space(180)
                      text: isAdd ? String(modelData.dest_team || "") : String(modelData.source_team || "")
                      color: root.muted
                      font.family: Style.font.family
                      font.pixelSize: Math.max(8, Style.font.caption - 2)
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
