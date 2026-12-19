import QtQuick
import QtQuick.Layouts
import qs.Commons
import "FantasyModel.js" as Model

// League Standings table with highlighted user team, playoff seed tint, streak, moves & FAAB.
Item {
  id: root

  required property var strings
  property var league: null
  property var standings: []
  property bool loading: false

  property color fg: "#e8edf6"
  property color muted: "#7c89a1"
  property color accent: "#22d3ee"
  property color okCol: "#34d399"
  property color critCol: "#f87171"
  property color cardBg: Qt.rgba(1, 1, 1, 0.04)
  property color cardBorder: Qt.rgba(1, 1, 1, 0.11)

  readonly property var rows: Model.toArray(standings)
  readonly property bool usesFaab: Boolean(league && league.uses_faab)
  readonly property int playoffSpots: rows.length >= 10 ? 6 : (rows.length >= 6 ? 4 : 2)

  implicitHeight: mainCol.implicitHeight

  function _t(key) {
    return root.strings ? root.strings.t(key) : ""
  }

  function _streakColor(s) {
    var txt = String(s || "").trim().toUpperCase()
    if (txt.indexOf("W") === 0) return root.okCol
    if (txt.indexOf("L") === 0) return root.critCol
    return root.muted
  }

  Column {
    id: mainCol
    width: parent.width
    spacing: Style.space(6)

    RowLayout {
      width: parent.width
      spacing: Style.space(6)
      PlainText {
        Layout.fillWidth: true
        text: root._t("standings.section") + (root.league && root.league.season ? (" · " + root.league.season) : "")
        color: root.muted
        font.family: Style.font.family
        font.pixelSize: Math.max(9, Style.font.caption - 1)
        font.bold: true
      }
      PlainText {
        visible: root.rows.length > 0
        text: root._t("standings.teamsCount").arg(root.rows.length)
        color: Qt.rgba(root.muted.r, root.muted.g, root.muted.b, 0.85)
        font.family: Style.font.family
        font.pixelSize: Math.max(8, Style.font.caption - 2)
      }
    }

    Rectangle {
      visible: root.rows.length === 0
      width: parent.width
      implicitHeight: Style.space(56)
      radius: Style.space(5)
      color: root.cardBg
      border.width: Style.spacing.hairline
      border.color: root.cardBorder
      PlainText {
        anchors.centerIn: parent
        text: root.loading ? root._t("status.loading") : root._t("standings.empty")
        color: root.muted
        font.family: Style.font.family
        font.pixelSize: Style.font.caption
      }
    }

    Rectangle {
      visible: root.rows.length > 0
      width: parent.width
      implicitHeight: tblCol.implicitHeight + Style.space(10)
      radius: Style.space(5)
      color: root.cardBg
      border.width: Style.spacing.hairline
      border.color: root.cardBorder

      Column {
        id: tblCol
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.margins: Style.space(5)
        spacing: Style.space(3)

        Rectangle {
          width: parent.width
          implicitHeight: Style.space(20)
          radius: Style.space(3)
          color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.06)

          RowLayout {
            anchors.fill: parent
            anchors.leftMargin: Style.space(6)
            anchors.rightMargin: Style.space(6)
            spacing: Style.space(5)

            PlainText { Layout.preferredWidth: Style.space(22); horizontalAlignment: Text.AlignHCenter; text: "#"; color: root.muted; font.family: Style.font.family; font.pixelSize: Math.max(8, Style.font.caption - 2); font.bold: true }
            PlainText { Layout.fillWidth: true; text: root._t("standings.colTeam"); color: root.muted; font.family: Style.font.family; font.pixelSize: Math.max(8, Style.font.caption - 2); font.bold: true }
            PlainText { Layout.preferredWidth: Style.space(52); horizontalAlignment: Text.AlignRight; text: root._t("standings.colRec"); color: root.fg; font.family: Style.font.family; font.pixelSize: Math.max(8, Style.font.caption - 2); font.bold: true }
            PlainText { Layout.preferredWidth: Style.space(30); horizontalAlignment: Text.AlignRight; text: "GB"; color: root.muted; font.family: Style.font.family; font.pixelSize: Math.max(8, Style.font.caption - 2); font.bold: true }
            PlainText { Layout.preferredWidth: Style.space(34); horizontalAlignment: Text.AlignRight; text: "STRK"; color: root.muted; font.family: Style.font.family; font.pixelSize: Math.max(8, Style.font.caption - 2); font.bold: true }
            PlainText { Layout.preferredWidth: Style.space(36); horizontalAlignment: Text.AlignRight; text: root._t("standings.colMoves"); color: root.muted; font.family: Style.font.family; font.pixelSize: Math.max(8, Style.font.caption - 2); font.bold: true }
            PlainText { visible: root.usesFaab; Layout.preferredWidth: Style.space(40); horizontalAlignment: Text.AlignRight; text: "FAAB"; color: root.muted; font.family: Style.font.family; font.pixelSize: Math.max(8, Style.font.caption - 2); font.bold: true }
          }
        }

        Flickable {
          width: parent.width
          height: Math.min(Style.space(396), stRowsCol.implicitHeight)
          contentWidth: width
          contentHeight: stRowsCol.implicitHeight
          clip: true
          boundsBehavior: Flickable.StopAtBounds

          Column {
            id: stRowsCol
            width: parent.width
            spacing: 1

            Repeater {
              model: root.rows
              delegate: Column {
                required property var modelData
                required property int index
                readonly property int rk: Number(modelData.rank) || (index + 1)
                readonly property bool mine: Boolean(modelData.is_mine)
                readonly property bool inPlayoffs: rk <= root.playoffSpots
                width: stRowsCol.width
                spacing: 0

                // Playoff cutoff divider
                Rectangle {
                  visible: rk === root.playoffSpots + 1
                  width: parent.width
                  height: Style.spacing.hairline
                  color: Qt.rgba(root.okCol.r, root.okCol.g, root.okCol.b, 0.45)
                }

                Rectangle {
                  width: parent.width
                  implicitHeight: Style.space(28)
                  radius: Style.space(3)
                  color: mine
                    ? Qt.rgba(root.accent.r, root.accent.g, root.accent.b, 0.14)
                    : (index % 2 === 1 ? Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.025) : "transparent")
                  border.width: mine ? Style.spacing.hairline : 0
                  border.color: mine ? Qt.rgba(root.accent.r, root.accent.g, root.accent.b, 0.55) : "transparent"

                  RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: Style.space(6)
                    anchors.rightMargin: Style.space(6)
                    spacing: Style.space(5)

                    Rectangle {
                      Layout.preferredWidth: Style.space(22)
                      Layout.preferredHeight: Style.space(18)
                      radius: Style.space(3)
                      color: inPlayoffs ? Qt.rgba(root.okCol.r, root.okCol.g, root.okCol.b, 0.15) : "transparent"
                      PlainText {
                        anchors.centerIn: parent
                        text: String(rk)
                        color: inPlayoffs ? root.okCol : root.muted
                        font.family: Style.font.family
                        font.pixelSize: Math.max(8, Style.font.caption - 2)
                        font.bold: inPlayoffs
                      }
                    }

                    Column {
                      Layout.fillWidth: true
                      spacing: 0
                      PlainText {
                        width: parent.width
                        elide: Text.ElideRight
                        text: String(modelData.name || "")
                        color: mine ? root.accent : root.fg
                        font.family: Style.font.family
                        font.pixelSize: Style.font.caption
                        font.bold: mine || inPlayoffs
                      }
                      PlainText {
                        visible: Boolean(modelData.manager)
                        width: parent.width
                        elide: Text.ElideRight
                        text: String(modelData.manager || "")
                        color: Qt.rgba(root.muted.r, root.muted.g, root.muted.b, 0.78)
                        font.family: Style.font.family
                        font.pixelSize: Math.max(7, Style.font.caption - 3)
                      }
                    }

                    PlainText { Layout.preferredWidth: Style.space(52); horizontalAlignment: Text.AlignRight; text: String(modelData.record || "-"); color: root.fg; font.family: Style.font.family; font.pixelSize: Math.max(9, Style.font.caption - 1); font.bold: true }
                    PlainText { Layout.preferredWidth: Style.space(30); horizontalAlignment: Text.AlignRight; text: String(modelData.gb || "-"); color: root.muted; font.family: Style.font.family; font.pixelSize: Math.max(9, Style.font.caption - 1) }
                    PlainText { Layout.preferredWidth: Style.space(34); horizontalAlignment: Text.AlignRight; text: String(modelData.streak || "-"); color: root._streakColor(modelData.streak); font.family: Style.font.family; font.pixelSize: Math.max(8, Style.font.caption - 2); font.bold: true }
                    PlainText { Layout.preferredWidth: Style.space(36); horizontalAlignment: Text.AlignRight; text: String(modelData.moves !== undefined ? modelData.moves : 0); color: root.muted; font.family: Style.font.family; font.pixelSize: Math.max(8, Style.font.caption - 2) }
                    PlainText {
                      visible: root.usesFaab
                      Layout.preferredWidth: Style.space(40)
                      horizontalAlignment: Text.AlignRight
                      text: (modelData.faab_balance !== undefined && modelData.faab_balance !== null) ? ("$" + String(modelData.faab_balance)) : "-"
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
