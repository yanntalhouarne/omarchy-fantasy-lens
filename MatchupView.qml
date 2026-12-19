import QtQuick
import QtQuick.Layouts
import qs.Commons
import qs.Ui
import "FantasyModel.js" as Model

// Weekly H2H Matchup hero card with category-by-category (or points) bars + full league scoreboard.
Item {
  id: root

  required property var strings
  property var league: null
  property var scoreboard: null
  property string myTeamKey: ""
  property int selectedWeek: 0
  property bool loading: false

  property color fg: "#e8edf6"
  property color muted: "#7c89a1"
  property color accent: "#22d3ee"
  property color okCol: "#34d399"
  property color warnCol: "#fbbf24"
  property color critCol: "#f87171"
  property color cardBg: Qt.rgba(1, 1, 1, 0.04)
  property color cardBorder: Qt.rgba(1, 1, 1, 0.11)

  signal weekRequested(int weekNum)

  readonly property int currentWeek: Number((league && league.current_week) || (scoreboard && scoreboard.week) || 1)
  readonly property int activeWeek: selectedWeek > 0 ? selectedWeek : currentWeek
  readonly property int startWeek: Number((league && league.start_week) || 1)
  readonly property int endWeek: Number((league && league.end_week) || 24)
  readonly property string scoringType: String((league && league.scoring_type) || "head")
  readonly property var myRawMatchup: Model.findMyMatchup(scoreboard, myTeamKey)
  readonly property var myAnalysis: Model.analyzeMatchup(myRawMatchup, scoringType, myTeamKey)
  readonly property var allMatchups: scoreboard ? Model.toArray(scoreboard.matchups) : []
  readonly property var otherMatchups: {
    var out = []
    for (var i = 0; i < allMatchups.length; i++) {
      if (allMatchups[i] !== myRawMatchup) out.push(allMatchups[i])
    }
    return out
  }

  implicitHeight: mainCol.implicitHeight

  function _t(key) {
    return root.strings ? root.strings.t(key) : ""
  }

  function _leadColor(state) {
    if (state === "winning") return root.okCol
    if (state === "trailing") return root.critCol
    return root.warnCol
  }

  function _leadLabel(state) {
    if (state === "winning") return root._t("matchup.winning")
    if (state === "trailing") return root._t("matchup.trailing")
    return root._t("matchup.tied")
  }

  Column {
    id: mainCol
    width: parent.width
    spacing: Style.space(7)

    // Header row: Section label + Week navigator
    RowLayout {
      width: parent.width
      spacing: Style.space(6)

      PlainText {
        Layout.fillWidth: true
        text: root._t("matchup.section")
        color: root.muted
        font.family: Style.font.family
        font.pixelSize: Math.max(9, Style.font.caption - 1)
        font.bold: true
      }

      Row {
        spacing: Style.space(3)
        Button {
          text: ""
          iconText: "󰅁"
          iconSize: Style.font.caption
          bordered: true
          horizontalPadding: Style.space(5)
          verticalPadding: Style.space(2)
          enabled: root.activeWeek > root.startWeek && !root.loading
          foreground: root.muted
          accent: root.accent
          onClicked: root.weekRequested(root.activeWeek - 1)
        }
        Rectangle {
          radius: Style.space(4)
          color: root.cardBg
          border.width: Style.spacing.hairline
          border.color: root.cardBorder
          implicitWidth: wkTxt.implicitWidth + Style.space(12)
          implicitHeight: Style.space(22)
          PlainText {
            id: wkTxt
            anchors.centerIn: parent
            text: root._t("matchup.weekLabel").arg(root.activeWeek)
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
          enabled: root.activeWeek < root.endWeek && !root.loading
          foreground: root.muted
          accent: root.accent
          onClicked: root.weekRequested(root.activeWeek + 1)
        }
      }
    }

    // Empty / loading state
    Rectangle {
      visible: !root.myAnalysis
      width: parent.width
      implicitHeight: Style.space(58)
      radius: Style.space(5)
      color: root.cardBg
      border.width: Style.spacing.hairline
      border.color: root.cardBorder
      PlainText {
        anchors.centerIn: parent
        text: root.loading ? root._t("status.loading") : root._t("matchup.empty")
        color: root.muted
        font.family: Style.font.family
        font.pixelSize: Style.font.caption
      }
    }

    // Hero My Matchup Card
    Rectangle {
      visible: Boolean(root.myAnalysis)
      width: parent.width
      implicitHeight: heroCol.implicitHeight + Style.space(16)
      radius: Style.space(6)
      color: Qt.rgba(root.accent.r, root.accent.g, root.accent.b, 0.06)
      border.width: Style.spacing.hairline
      border.color: Qt.rgba(root.accent.r, root.accent.g, root.accent.b, 0.36)

      Column {
        id: heroCol
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.margins: Style.space(8)
        spacing: Style.space(7)

        // Scoreboard Banner: My Team [Score] — [Score] Opponent
        RowLayout {
          width: parent.width
          spacing: Style.space(8)

          // My team column
          Column {
            Layout.fillWidth: true
            Layout.preferredWidth: 1
            spacing: 1
            PlainText {
              width: parent.width
              elide: Text.ElideRight
              text: String((root.myAnalysis && root.myAnalysis.myTeam && root.myAnalysis.myTeam.name) || "")
              color: root.accent
              font.family: Style.font.family
              font.pixelSize: Style.font.bodySmall
              font.bold: true
            }
            PlainText {
              width: parent.width
              elide: Text.ElideRight
              text: {
                var t = root.myAnalysis && root.myAnalysis.myTeam
                if (!t) return ""
                var parts = []
                if (t.rank > 0) parts.push("#" + t.rank)
                if (t.record) parts.push(t.record)
                return parts.join(" · ")
              }
              color: root.muted
              font.family: Style.font.family
              font.pixelSize: Math.max(8, Style.font.caption - 2)
            }
          }

          // Center Score & Lead Badge
          Column {
            Layout.alignment: Qt.AlignVCenter
            spacing: Style.space(2)

            Row {
              anchors.horizontalCenter: parent.horizontalCenter
              spacing: Style.space(6)
              PlainText {
                text: String((root.myAnalysis && root.myAnalysis.myScoreStr) || "0")
                color: root.myAnalysis && root.myAnalysis.leadState === "winning" ? root.okCol : root.fg
                font.family: Style.font.family
                font.pixelSize: Math.round(Style.font.body + 4)
                font.bold: true
              }
              PlainText {
                text: "–"
                color: root.muted
                font.family: Style.font.family
                font.pixelSize: Math.round(Style.font.body + 2)
              }
              PlainText {
                text: String((root.myAnalysis && root.myAnalysis.oppScoreStr) || "0")
                color: root.myAnalysis && root.myAnalysis.leadState === "trailing" ? root.critCol : root.fg
                font.family: Style.font.family
                font.pixelSize: Math.round(Style.font.body + 4)
                font.bold: true
              }
            }

            Rectangle {
              anchors.horizontalCenter: parent.horizontalCenter
              radius: Style.space(3)
              implicitWidth: leadLbl.implicitWidth + Style.space(10)
              implicitHeight: Style.space(16)
              color: {
                var c = root._leadColor(root.myAnalysis ? root.myAnalysis.leadState : "tied")
                return Qt.rgba(c.r, c.g, c.b, 0.18)
              }
              border.width: Style.spacing.hairline
              border.color: root._leadColor(root.myAnalysis ? root.myAnalysis.leadState : "tied")
              PlainText {
                id: leadLbl
                anchors.centerIn: parent
                text: root._leadLabel(root.myAnalysis ? root.myAnalysis.leadState : "tied")
                color: root._leadColor(root.myAnalysis ? root.myAnalysis.leadState : "tied")
                font.family: Style.font.family
                font.pixelSize: Math.max(7, Style.font.caption - 3)
                font.bold: true
              }
            }
          }

          // Opponent team column
          Column {
            Layout.fillWidth: true
            Layout.preferredWidth: 1
            spacing: 1
            PlainText {
              width: parent.width
              horizontalAlignment: Text.AlignRight
              elide: Text.ElideRight
              text: String((root.myAnalysis && root.myAnalysis.oppTeam && root.myAnalysis.oppTeam.name) || "")
              color: root.fg
              font.family: Style.font.family
              font.pixelSize: Style.font.bodySmall
              font.bold: true
            }
            PlainText {
              width: parent.width
              horizontalAlignment: Text.AlignRight
              elide: Text.ElideRight
              text: {
                var t = root.myAnalysis && root.myAnalysis.oppTeam
                if (!t) return ""
                var parts = []
                if (t.rank > 0) parts.push("#" + t.rank)
                if (t.record) parts.push(t.record)
                return parts.join(" · ")
              }
              color: root.muted
              font.family: Style.font.family
              font.pixelSize: Math.max(8, Style.font.caption - 2)
            }
          }
        }

        Rectangle {
          visible: root.myAnalysis && root.myAnalysis.categories.length > 0
          width: parent.width
          height: Style.spacing.hairline
          color: root.cardBorder
        }

        // H2H Category-by-Category Split Bars (9-Cat / 8-Cat)
        Flickable {
          visible: root.myAnalysis && root.myAnalysis.categories.length > 0
          width: parent.width
          height: Math.min(Style.space(232), catsCol.implicitHeight)
          contentWidth: width
          contentHeight: catsCol.implicitHeight
          clip: true
          boundsBehavior: Flickable.StopAtBounds

          Column {
            id: catsCol
            width: parent.width
            spacing: Style.space(5)

            Repeater {
              model: root.myAnalysis ? root.myAnalysis.categories : []
              delegate: Column {
                required property var modelData
                width: catsCol.width
                spacing: Style.space(2)

                RowLayout {
                  width: parent.width
                  spacing: Style.space(6)

                  PlainText {
                    Layout.preferredWidth: Style.space(90)
                    text: String(modelData.myVal || "-")
                    color: modelData.winner === "mine" ? root.okCol : (modelData.winner === "tie" ? root.fg : root.muted)
                    font.family: Style.font.family
                    font.pixelSize: Math.max(9, Style.font.caption - 1)
                    font.bold: modelData.winner === "mine"
                  }

                  PlainText {
                    Layout.fillWidth: true
                    horizontalAlignment: Text.AlignHCenter
                    text: String(modelData.label || "")
                    color: root.muted
                    font.family: Style.font.family
                    font.pixelSize: Math.max(8, Style.font.caption - 2)
                    font.bold: true
                  }

                  PlainText {
                    Layout.preferredWidth: Style.space(90)
                    horizontalAlignment: Text.AlignRight
                    text: String(modelData.oppVal || "-")
                    color: modelData.winner === "opp" ? root.critCol : (modelData.winner === "tie" ? root.fg : root.muted)
                    font.family: Style.font.family
                    font.pixelSize: Math.max(9, Style.font.caption - 1)
                    font.bold: modelData.winner === "opp"
                  }
                }

                Item {
                  width: parent.width
                  height: Style.space(4)

                  Rectangle {
                    anchors.left: parent.left
                    anchors.top: parent.top
                    anchors.bottom: parent.bottom
                    width: Math.max(4, Math.floor((parent.width - 2) * modelData.myPct))
                    radius: 2
                    color: modelData.winner === "mine"
                      ? root.okCol
                      : Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.16)
                  }
                  Rectangle {
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.bottom: parent.bottom
                    width: Math.max(4, Math.floor((parent.width - 2) * modelData.oppPct))
                    radius: 2
                    color: modelData.winner === "opp"
                      ? root.critCol
                      : Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.16)
                  }
                }
              }
            }
          }
        }
      }
    }

    // Other Matchups Around the League
    Column {
      visible: root.otherMatchups.length > 0
      width: parent.width
      spacing: Style.space(4)

      PlainText {
        text: root._t("matchup.aroundLeague")
        color: root.muted
        font.family: Style.font.family
        font.pixelSize: Math.max(8, Style.font.caption - 2)
        font.bold: true
      }

      Flickable {
        width: parent.width
        height: Math.min(Style.space(130), otherCol.implicitHeight)
        contentWidth: width
        contentHeight: otherCol.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds

        Column {
          id: otherCol
          width: parent.width
          spacing: Style.space(4)

          Repeater {
            model: root.otherMatchups
            delegate: Rectangle {
              required property var modelData
              readonly property var ana: Model.analyzeMatchup(modelData, root.scoringType, "")
              width: otherCol.width
              implicitHeight: Style.space(28)
              radius: Style.space(4)
              color: root.cardBg
              border.width: Style.spacing.hairline
              border.color: root.cardBorder

              RowLayout {
                anchors.fill: parent
                anchors.leftMargin: Style.space(8)
                anchors.rightMargin: Style.space(8)
                spacing: Style.space(6)

                PlainText {
                  Layout.fillWidth: true
                  Layout.preferredWidth: 1
                  elide: Text.ElideRight
                  text: String((ana && ana.myTeam && ana.myTeam.name) || "")
                  color: ana && ana.leadState === "winning" ? root.fg : root.muted
                  font.family: Style.font.family
                  font.pixelSize: Math.max(9, Style.font.caption - 1)
                  font.bold: ana && ana.leadState === "winning"
                }

                Rectangle {
                  radius: Style.space(3)
                  color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.06)
                  implicitWidth: scTxt.implicitWidth + Style.space(10)
                  implicitHeight: Style.space(18)
                  PlainText {
                    id: scTxt
                    anchors.centerIn: parent
                    text: ana ? ana.pillScore : "-"
                    color: root.fg
                    font.family: Style.font.family
                    font.pixelSize: Math.max(8, Style.font.caption - 2)
                    font.bold: true
                  }
                }

                PlainText {
                  Layout.fillWidth: true
                  Layout.preferredWidth: 1
                  horizontalAlignment: Text.AlignRight
                  elide: Text.ElideRight
                  text: String((ana && ana.oppTeam && ana.oppTeam.name) || "")
                  color: ana && ana.leadState === "trailing" ? root.fg : root.muted
                  font.family: Style.font.family
                  font.pixelSize: Math.max(9, Style.font.caption - 1)
                  font.bold: ana && ana.leadState === "trailing"
                }
              }
            }
          }
        }
      }
    }
  }
}
