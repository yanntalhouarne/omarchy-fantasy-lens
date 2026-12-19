import QtQuick
import QtQuick.Layouts
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "FantasyModel.js" as Model

// 4-tab Yahoo Fantasy Basketball cockpit hosted inside KeyboardPanel:
//   1. Matchup   — Weekly H2H hero matchup + category bars + league scoreboard
//   2. Roster    — Daily NBA lineup with date navigation & guarded 2-click slot moves
//   3. Standings — League table with highlighted user team, record, streak, moves & FAAB
//   4. Waivers   — Free agent / waiver browser (with guarded Add/Drop) + recent transactions
// Plus zero-terminal Yahoo OAuth setup & league picker drawer with unmistakable Back button.
Item {
  id: popup

  required property var strings
  property bool open: false
  property string activeTab: "matchup" // "matchup" | "roster" | "standings" | "waivers"
  property bool setupOpen: false
  property string barDisplayMode: "icon"
  property bool readOnlyMode: false

  property bool configured: false
  property bool loggedIn: false
  property bool needsLeagueSelect: false
  property bool canWrite: false
  property string authScope: "fspt-w"
  property string redirectUri: "https://127.0.0.1:8765/callback"
  property string clientIdHint: ""
  property string selectedLeagueKey: ""

  property var league: null
  property var leagues: []
  property string myTeamKey: ""
  property var scoreboard: null
  property var roster: null
  property var standings: []
  property var freeAgents: []
  property var transactions: []

  property int selectedWeek: 0
  property string activeRosterDate: Model.todayIso()

  property bool loadingSnapshot: false
  property bool loadingRoster: false
  property bool loadingPlayers: false
  property bool busyAuth: false
  property bool busyMove: false
  property string lastError: ""
  property string toastText: ""
  property bool toastIsError: false

  // Clipboard paste routing into Setup text inputs
  property string pastedClientId: ""
  property string pastedClientSecret: ""
  property string pastedAuthCode: ""
  property int pasteCounter: 0

  signal tabSelected(string tab)
  signal setupToggled()
  signal barDisplayChanged(string mode)
  signal closeRequested()
  signal refreshRequested()
  signal openWebRequested(string url, string label)
  signal saveAndLoginRequested(string clientId, string clientSecret, string scope)
  signal loginOnlyRequested()
  signal verifyCodeRequested(string code)
  signal logoutRequested()
  signal selectLeagueRequested(string leagueKey)
  signal weekRequested(int weekNum)
  signal rosterDateRequested(string isoDate)
  signal lineupMoveRequested(string isoDate, string playerKey, string playerName, string targetSlot)
  signal searchPlayersRequested(string status, string position, string query)
  signal addDropRequested(string addKey, string dropKey, string faabBid, string addName)
  signal pasteRequested(string targetField)
  signal copyRedirectRequested(string uri)

  implicitWidth: Style.space(616)
  implicitHeight: mainCol.implicitHeight
  readonly property alias defaultFocusTarget: keySink

  readonly property color fg: Commons.Color.popups.text
  readonly property color muted: Commons.Color.muted
  readonly property color accent: Commons.Color.accent
  readonly property color warnCol: Commons.Color.warning
  readonly property color critCol: Commons.Color.urgent
  readonly property color okCol: "#34d399"
  readonly property color cardBg: Qt.rgba(fg.r, fg.g, fg.b, 0.04)
  readonly property color cardBorder: Qt.rgba(fg.r, fg.g, fg.b, 0.11)

  readonly property bool ready: configured && loggedIn && !needsLeagueSelect
  readonly property bool showSetupDrawer: setupOpen || !ready
  readonly property bool effectiveCanEdit: canWrite && !readOnlyMode
  readonly property string leagueWebUrl: {
    var u = league && league.url ? Model.sanitizeWebUrl(league.url) : ""
    return u || Model.YAHOO_FANTASY_HOME
  }

  property string draftScope: authScope || "fspt-w"
  onAuthScopeChanged: if (authScope) draftScope = authScope
  onPasteCounterChanged: {
    if (pastedClientId) {
      clientIdField.text = pastedClientId
      pastedClientId = ""
    }
    if (pastedClientSecret) {
      clientSecretField.text = pastedClientSecret
      pastedClientSecret = ""
    }
    if (pastedAuthCode) {
      authCodeField.text = pastedAuthCode
      pastedAuthCode = ""
    }
  }

  function _cardRadius() {
    var cr = Style.cornerRadius
    if (cr <= 0) return Style.space(4)
    return Math.min(cr, Style.space(8))
  }

  Item {
    id: keySink
    focus: popup.open && !clientIdField.activeFocus && !clientSecretField.activeFocus && !authCodeField.activeFocus
    Keys.onPressed: function(event) {
      if (event.key === Qt.Key_Escape) {
        if (popup.ready && popup.setupOpen) {
          popup.setupToggled()
        } else {
          popup.closeRequested()
        }
        event.accepted = true
      } else if (popup.ready && event.key === Qt.Key_1) {
        popup.tabSelected("matchup"); event.accepted = true
      } else if (popup.ready && event.key === Qt.Key_2) {
        popup.tabSelected("roster"); event.accepted = true
      } else if (popup.ready && event.key === Qt.Key_3) {
        popup.tabSelected("standings"); event.accepted = true
      } else if (popup.ready && event.key === Qt.Key_4) {
        popup.tabSelected("waivers"); event.accepted = true
      } else if (popup.ready && event.key === Qt.Key_R && !(event.modifiers & Qt.ControlModifier)) {
        popup.refreshRequested(); event.accepted = true
      }
    }
  }

  Column {
    id: mainCol
    width: parent.width
    spacing: Style.space(8)

    // ==================== HEADER ====================
    RowLayout {
      width: parent.width
      spacing: Style.space(6)

      FantasyLensIcon {
        Layout.preferredWidth: Style.space(18)
        Layout.preferredHeight: Style.space(18)
        iconColor: popup.ready ? popup.accent : popup.fg
        Layout.alignment: Qt.AlignVCenter
      }

      Column {
        Layout.fillWidth: true
        Layout.minimumWidth: Style.space(90)
        spacing: 1
        PlainText {
          width: parent.width
          elide: Text.ElideRight
          text: strings.t("plugin.name")
          color: popup.fg
          font.family: Style.font.family
          font.pixelSize: Style.font.body
          font.bold: true
        }
        PlainText {
          width: parent.width
          elide: Text.ElideRight
          text: {
            if (!popup.configured || !popup.loggedIn) return strings.t("header.unconfigured")
            if (popup.needsLeagueSelect) return strings.t("header.pickLeague")
            var nm = String((popup.league && popup.league.name) || strings.t("plugin.name"))
            var wk = Number((popup.league && popup.league.current_week) || 0)
            return wk > 0 ? strings.t("header.leagueWeek").arg(nm).arg(wk) : nm
          }
          color: popup.muted
          font.family: Style.font.family
          font.pixelSize: Style.font.caption
        }
      }

      // Always-visible 4-tab strip (when connected)
      Rectangle {
        visible: popup.ready
        radius: popup._cardRadius()
        color: popup.cardBg
        border.width: Style.spacing.hairline
        border.color: popup.cardBorder
        implicitWidth: tabRow.implicitWidth + Style.space(4)
        implicitHeight: Style.space(26)

        Row {
          id: tabRow
          anchors.centerIn: parent
          spacing: Style.space(2)

          Repeater {
            model: [
              { id: "matchup", glyph: "󰞇", label: strings.t("tab.matchup") },
              { id: "roster", glyph: "󰘱", label: strings.t("tab.roster") },
              { id: "standings", glyph: "󰔸", label: strings.t("tab.standings") },
              { id: "waivers", glyph: "󰓡", label: strings.t("tab.waivers") }
            ]
            delegate: Rectangle {
              required property var modelData
              readonly property bool active: !popup.showSetupDrawer && popup.activeTab === modelData.id
              radius: Math.max(2, popup._cardRadius() - 2)
              color: active ? Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.22) : "transparent"
              implicitWidth: tLblRow.implicitWidth + Style.space(8)
              implicitHeight: Style.space(22)

              Row {
                id: tLblRow
                anchors.centerIn: parent
                spacing: Style.space(3)
                PlainText { text: modelData.glyph; color: active ? popup.accent : popup.muted; font.family: Style.font.family; font.pixelSize: Style.font.caption; anchors.verticalCenter: parent.verticalCenter }
                PlainText { text: modelData.label; color: active ? popup.fg : popup.muted; font.family: Style.font.family; font.pixelSize: Math.max(9, Style.font.caption - 1); font.bold: active; anchors.verticalCenter: parent.verticalCenter }
              }

              MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: popup.tabSelected(modelData.id)
              }
            }
          }
        }
      }

      // Inline Icon / Pill toggle
      Rectangle {
        radius: Math.max(2, popup._cardRadius() - 2)
        color: popup.cardBg
        border.width: Style.spacing.hairline
        border.color: popup.cardBorder
        implicitWidth: bdTxt.implicitWidth + Style.space(8)
        implicitHeight: Style.space(24)
        PlainText {
          id: bdTxt
          anchors.centerIn: parent
          text: popup.barDisplayMode === "pill" ? strings.t("action.barPill") : strings.t("action.barIcon")
          color: popup.muted
          font.family: Style.font.family
          font.pixelSize: Math.max(9, Style.font.caption - 1)
          font.bold: true
        }
        MouseArea {
          anchors.fill: parent
          cursorShape: Qt.PointingHandCursor
          onClicked: popup.barDisplayChanged(popup.barDisplayMode === "pill" ? "icon" : "pill")
        }
      }

      // 1-click Open Yahoo Fantasy Web UI
      Button {
        visible: popup.ready
        text: ""
        iconText: "󰏌"
        iconSize: Style.font.bodySmall
        bordered: true
        horizontalPadding: Style.space(6)
        verticalPadding: Style.space(3)
        tooltipText: Model.neutralizeMarkup(strings.t("action.openYahoo"))
        foreground: popup.accent
        accent: popup.accent
        onClicked: popup.openWebRequested(popup.leagueWebUrl, "Yahoo Fantasy")
      }

      // Settings / Auth button
      Button {
        text: ""
        iconText: "󰒓"
        iconSize: Style.font.bodySmall
        bordered: true
        active: popup.showSetupDrawer
        horizontalPadding: Style.space(6)
        verticalPadding: Style.space(3)
        tooltipText: Model.neutralizeMarkup(popup.ready && popup.showSetupDrawer ? strings.t("action.back") : strings.t("action.settings"))
        foreground: popup.showSetupDrawer ? popup.accent : popup.muted
        accent: popup.accent
        onClicked: popup.setupToggled()
      }

      // Refresh button
      Button {
        visible: popup.ready
        text: ""
        iconText: "󰑐"
        iconSize: Style.font.bodySmall
        bordered: true
        horizontalPadding: Style.space(6)
        verticalPadding: Style.space(3)
        tooltipText: Model.neutralizeMarkup(strings.t("action.refresh"))
        foreground: (popup.loadingSnapshot || popup.loadingRoster || popup.loadingPlayers) ? popup.accent : popup.muted
        accent: popup.accent
        onClicked: popup.refreshRequested()
      }
    }

    // ==================== TOAST / ERROR BANNER ====================
    Rectangle {
      visible: Boolean(popup.toastText || popup.lastError)
      width: parent.width
      implicitHeight: bannerTxt.implicitHeight + Style.space(10)
      radius: popup._cardRadius()
      color: (popup.toastIsError || (!popup.toastText && popup.lastError))
        ? Qt.rgba(popup.critCol.r, popup.critCol.g, popup.critCol.b, 0.14)
        : Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.14)
      border.width: Style.spacing.hairline
      border.color: (popup.toastIsError || (!popup.toastText && popup.lastError))
        ? Qt.rgba(popup.critCol.r, popup.critCol.g, popup.critCol.b, 0.45)
        : Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.45)

      PlainText {
        id: bannerTxt
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        anchors.margins: Style.space(8)
        wrapMode: Text.WordWrap
        text: popup.toastText || popup.lastError
        color: popup.fg
        font.family: Style.font.family
        font.pixelSize: Style.font.caption
      }
    }

    // ==================== YAHOO OAUTH SETUP & LEAGUE PICKER DRAWER ====================
    Rectangle {
      visible: popup.showSetupDrawer
      width: parent.width
      implicitHeight: setupCol.implicitHeight + Style.space(18)
      radius: popup._cardRadius()
      color: popup.cardBg
      border.width: Style.spacing.hairline
      border.color: popup.cardBorder

      Column {
        id: setupCol
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.margins: Style.space(9)
        spacing: Style.space(8)

        // Drawer header with unmistakable Back button
        RowLayout {
          width: parent.width
          spacing: Style.space(6)

          Button {
            visible: popup.ready
            text: strings.t("action.back")
            iconText: Commons.I18n.rightToLeft ? "󰁔" : "󰁍"
            fontSize: Math.max(9, Style.font.caption - 1)
            iconSize: Math.max(10, Style.font.caption)
            bordered: true
            horizontalPadding: Style.space(7)
            verticalPadding: Style.space(2)
            foreground: popup.accent
            accent: popup.accent
            onClicked: popup.setupToggled()
          }

          PlainText {
            Layout.fillWidth: true
            elide: Text.ElideRight
            text: strings.t("setup.title")
            color: popup.fg
            font.family: Style.font.family
            font.pixelSize: Style.font.caption
            font.bold: true
          }

          Rectangle {
            radius: Style.space(3)
            implicitWidth: stBadge.implicitWidth + Style.space(10)
            implicitHeight: Style.space(18)
            color: popup.loggedIn
              ? Qt.rgba(popup.okCol.r, popup.okCol.g, popup.okCol.b, 0.16)
              : Qt.rgba(popup.warnCol.r, popup.warnCol.g, popup.warnCol.b, 0.16)
            PlainText {
              id: stBadge
              anchors.centerIn: parent
              text: popup.loggedIn ? strings.t("setup.connected") : strings.t("setup.disconnected")
              color: popup.loggedIn ? popup.okCol : popup.warnCol
              font.family: Style.font.family
              font.pixelSize: Math.max(8, Style.font.caption - 2)
              font.bold: true
            }
          }
        }

        // League selector (shown when signed in and leagues are known)
        Column {
          visible: popup.loggedIn && Model.toArray(popup.leagues).length > 0
          width: parent.width
          spacing: Style.space(4)

          PlainText {
            text: strings.t("setup.leaguesTitle")
            color: popup.fg
            font.family: Style.font.family
            font.pixelSize: Math.max(9, Style.font.caption - 1)
            font.bold: true
          }

          Repeater {
            model: Model.toArray(popup.leagues)
            delegate: Rectangle {
              required property var modelData
              readonly property bool active: String(modelData.league_key || "") === popup.selectedLeagueKey
              width: setupCol.width
              implicitHeight: Style.space(28)
              radius: Style.space(4)
              color: active ? Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.16) : Qt.rgba(popup.fg.r, popup.fg.g, popup.fg.b, 0.03)
              border.width: Style.spacing.hairline
              border.color: active ? popup.accent : popup.cardBorder

              RowLayout {
                anchors.fill: parent
                anchors.leftMargin: Style.space(8)
                anchors.rightMargin: Style.space(8)
                spacing: Style.space(6)
                PlainText {
                  Layout.fillWidth: true
                  elide: Text.ElideRight
                  text: String(modelData.name || modelData.league_key || "")
                  color: active ? popup.accent : popup.fg
                  font.family: Style.font.family
                  font.pixelSize: Style.font.caption
                  font.bold: active
                }
                PlainText {
                  text: String(modelData.season || "") + (modelData.num_teams ? (" · " + modelData.num_teams + "T") : "")
                  color: popup.muted
                  font.family: Style.font.family
                  font.pixelSize: Math.max(8, Style.font.caption - 2)
                }
                PlainText {
                  visible: active
                  text: "✓"
                  color: popup.accent
                  font.family: Style.font.family
                  font.pixelSize: Style.font.caption
                  font.bold: true
                }
              }

              MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: popup.selectLeagueRequested(String(modelData.league_key || ""))
              }
            }
          }
        }

        // Step-by-step Yahoo Developer App instructions
        Rectangle {
          width: parent.width
          implicitHeight: helpCol.implicitHeight + Style.space(12)
          radius: Style.space(4)
          color: Qt.rgba(popup.fg.r, popup.fg.g, popup.fg.b, 0.03)
          border.width: Style.spacing.hairline
          border.color: popup.cardBorder

          Column {
            id: helpCol
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: Style.space(6)
            spacing: Style.space(4)

            RowLayout {
              width: parent.width
              PlainText {
                Layout.fillWidth: true
                text: strings.t("setup.guideTitle")
                color: popup.fg
                font.family: Style.font.family
                font.pixelSize: Math.max(9, Style.font.caption - 1)
                font.bold: true
              }
              Button {
                text: strings.t("setup.openConsole")
                iconText: "󰏌"
                fontSize: Math.max(8, Style.font.caption - 2)
                iconSize: Math.max(9, Style.font.caption - 1)
                bordered: true
                horizontalPadding: Style.space(7)
                verticalPadding: Style.space(2)
                foreground: popup.accent
                accent: popup.accent
                onClicked: popup.openWebRequested(Model.YAHOO_CONSOLE_URL, "Yahoo Developer Console")
              }
            }

            PlainText {
              width: parent.width
              wrapMode: Text.WordWrap
              text: strings.t("setup.guideBody")
              color: popup.muted
              font.family: Style.font.family
              font.pixelSize: Math.max(8, Style.font.caption - 2)
            }

            // 1-click copyable Redirect URI row
            RowLayout {
              width: parent.width
              spacing: Style.space(5)

              PlainText {
                text: strings.t("setup.redirectUriLabel")
                color: popup.muted
                font.family: Style.font.family
                font.pixelSize: Math.max(8, Style.font.caption - 2)
                Layout.alignment: Qt.AlignVCenter
              }

              Rectangle {
                Layout.fillWidth: true
                implicitHeight: Style.space(22)
                radius: Style.space(3)
                color: Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.08)
                border.width: Style.spacing.hairline
                border.color: Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.35)

                PlainText {
                  anchors.fill: parent
                  anchors.leftMargin: Style.space(6)
                  anchors.rightMargin: Style.space(6)
                  verticalAlignment: Text.AlignVCenter
                  elide: Text.ElideRight
                  text: popup.redirectUri || "https://127.0.0.1:8765/callback"
                  color: popup.accent
                  font.family: Style.font.family
                  font.pixelSize: Math.max(8, Style.font.caption - 2)
                  font.bold: true
                }

                MouseArea {
                  anchors.fill: parent
                  cursorShape: Qt.PointingHandCursor
                  onClicked: popup.copyRedirectRequested(popup.redirectUri || "https://127.0.0.1:8765/callback")
                }
              }

              Button {
                text: strings.t("action.copy")
                iconText: "󰆏"
                fontSize: Math.max(8, Style.font.caption - 2)
                iconSize: Math.max(9, Style.font.caption - 1)
                bordered: true
                horizontalPadding: Style.space(7)
                verticalPadding: Style.space(2)
                foreground: popup.accent
                accent: popup.accent
                onClicked: popup.copyRedirectRequested(popup.redirectUri || "https://127.0.0.1:8765/callback")
              }
            }
          }
        }

        // Step 2: Yahoo Verification Code Box (shown whenever app is configured & not yet signed in)
        Rectangle {
          visible: popup.configured && !popup.loggedIn
          width: parent.width
          implicitHeight: verifyCol.implicitHeight + Style.space(14)
          radius: Style.space(4)
          color: Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.10)
          border.width: Style.spacing.hairline
          border.color: Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.55)

          Column {
            id: verifyCol
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: Style.space(7)
            spacing: Style.space(5)

            RowLayout {
              width: parent.width
              spacing: Style.space(6)
              PlainText {
                Layout.fillWidth: true
                text: strings.t("setup.verifyTitle")
                color: popup.fg
                font.family: Style.font.family
                font.pixelSize: Math.max(9, Style.font.caption - 1)
                font.bold: true
              }
              Button {
                text: strings.t("setup.openYahooLogin")
                iconText: "󰏌"
                fontSize: Math.max(8, Style.font.caption - 2)
                iconSize: Math.max(9, Style.font.caption - 1)
                bordered: true
                horizontalPadding: Style.space(8)
                verticalPadding: Style.space(2)
                foreground: popup.accent
                accent: popup.accent
                enabled: !popup.busyAuth
                onClicked: popup.loginOnlyRequested()
              }
            }

            RowLayout {
              width: parent.width
              spacing: Style.space(5)
              Rectangle {
                Layout.fillWidth: true
                implicitHeight: Style.space(26)
                radius: Style.space(4)
                color: Qt.rgba(popup.fg.r, popup.fg.g, popup.fg.b, 0.06)
                border.width: Style.spacing.hairline
                border.color: authCodeField.activeFocus ? popup.accent : popup.cardBorder
                TextInput {
                  id: authCodeField
                  anchors.fill: parent
                  anchors.margins: Style.space(5)
                  color: popup.fg
                  selectionColor: Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.35)
                  font.family: Style.font.family
                  font.pixelSize: Style.font.caption
                  clip: true
                  onAccepted: {
                    if (authCodeField.text.trim().length > 0 && !popup.busyAuth) {
                      var c = authCodeField.text.trim()
                      authCodeField.text = ""
                      popup.verifyCodeRequested(c)
                    }
                  }
                  PlainText {
                    visible: !authCodeField.text
                    anchors.verticalCenter: parent.verticalCenter
                    text: strings.t("setup.codePlaceholder")
                    color: Qt.rgba(popup.muted.r, popup.muted.g, popup.muted.b, 0.65)
                    font.family: Style.font.family
                    font.pixelSize: Math.max(9, Style.font.caption - 1)
                  }
                }
              }
              Button {
                text: strings.t("action.paste")
                iconText: "󰆒"
                fontSize: Math.max(8, Style.font.caption - 2)
                bordered: true
                horizontalPadding: Style.space(7)
                verticalPadding: Style.space(2)
                foreground: popup.muted
                accent: popup.accent
                onClicked: popup.pasteRequested("authCode")
              }
              Button {
                text: popup.busyAuth ? strings.t("setup.signingIn") : strings.t("setup.completeSignIn")
                fontSize: Math.max(8, Style.font.caption - 2)
                bordered: true
                horizontalPadding: Style.space(8)
                verticalPadding: Style.space(2)
                foreground: popup.okCol
                accent: popup.okCol
                enabled: !popup.busyAuth && authCodeField.text.trim().length > 0
                onClicked: {
                  var c = authCodeField.text.trim()
                  authCodeField.text = ""
                  popup.verifyCodeRequested(c)
                }
              }
            }
          }
        }

        // Client ID input + Paste
        Column {
          width: parent.width
          spacing: Style.space(3)
          PlainText {
            text: strings.t("setup.clientIdLabel") + (popup.configured && popup.clientIdHint ? (" (" + popup.clientIdHint + ")") : "")
            color: popup.muted
            font.family: Style.font.family
            font.pixelSize: Math.max(8, Style.font.caption - 2)
          }
          RowLayout {
            width: parent.width
            spacing: Style.space(5)
            Rectangle {
              Layout.fillWidth: true
              implicitHeight: Style.space(26)
              radius: Style.space(4)
              color: Qt.rgba(popup.fg.r, popup.fg.g, popup.fg.b, 0.05)
              border.width: Style.spacing.hairline
              border.color: clientIdField.activeFocus ? popup.accent : popup.cardBorder
              TextInput {
                id: clientIdField
                anchors.fill: parent
                anchors.margins: Style.space(5)
                color: popup.fg
                selectionColor: Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.35)
                font.family: Style.font.family
                font.pixelSize: Style.font.caption
                clip: true
                PlainText {
                  visible: !clientIdField.text
                  anchors.verticalCenter: parent.verticalCenter
                  text: strings.t("setup.clientIdPlaceholder")
                  color: Qt.rgba(popup.muted.r, popup.muted.g, popup.muted.b, 0.60)
                  font.family: Style.font.family
                  font.pixelSize: Math.max(9, Style.font.caption - 1)
                }
              }
            }
            Button {
              text: strings.t("action.paste")
              iconText: "󰆒"
              fontSize: Math.max(8, Style.font.caption - 2)
              bordered: true
              horizontalPadding: Style.space(7)
              verticalPadding: Style.space(2)
              foreground: popup.muted
              accent: popup.accent
              onClicked: popup.pasteRequested("clientId")
            }
          }
        }

        // Client Secret input (masked) + Paste
        Column {
          width: parent.width
          spacing: Style.space(3)
          PlainText {
            text: strings.t("setup.clientSecretLabel")
            color: popup.muted
            font.family: Style.font.family
            font.pixelSize: Math.max(8, Style.font.caption - 2)
          }
          RowLayout {
            width: parent.width
            spacing: Style.space(5)
            Rectangle {
              Layout.fillWidth: true
              implicitHeight: Style.space(26)
              radius: Style.space(4)
              color: Qt.rgba(popup.fg.r, popup.fg.g, popup.fg.b, 0.05)
              border.width: Style.spacing.hairline
              border.color: clientSecretField.activeFocus ? popup.accent : popup.cardBorder
              TextInput {
                id: clientSecretField
                anchors.fill: parent
                anchors.margins: Style.space(5)
                echoMode: TextInput.Password
                color: popup.fg
                selectionColor: Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.35)
                font.family: Style.font.family
                font.pixelSize: Style.font.caption
                clip: true
                PlainText {
                  visible: !clientSecretField.text
                  anchors.verticalCenter: parent.verticalCenter
                  text: strings.t("setup.clientSecretPlaceholder")
                  color: Qt.rgba(popup.muted.r, popup.muted.g, popup.muted.b, 0.60)
                  font.family: Style.font.family
                  font.pixelSize: Math.max(9, Style.font.caption - 1)
                }
              }
            }
            Button {
              text: strings.t("action.paste")
              iconText: "󰆒"
              fontSize: Math.max(8, Style.font.caption - 2)
              bordered: true
              horizontalPadding: Style.space(7)
              verticalPadding: Style.space(2)
              foreground: popup.muted
              accent: popup.accent
              onClicked: popup.pasteRequested("clientSecret")
            }
          }
        }

        // Permission Scope toggle (Read & Write vs Read-only)
        RowLayout {
          width: parent.width
          spacing: Style.space(6)
          PlainText {
            text: strings.t("setup.scopeLabel")
            color: popup.muted
            font.family: Style.font.family
            font.pixelSize: Math.max(8, Style.font.caption - 2)
          }
          Repeater {
            model: [
              { id: "fspt-w", label: strings.t("setup.scopeWrite") },
              { id: "fspt-r", label: strings.t("setup.scopeRead") }
            ]
            delegate: Rectangle {
              required property var modelData
              readonly property bool active: popup.draftScope === modelData.id
              radius: Style.space(3)
              color: active ? Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.18) : popup.cardBg
              border.width: Style.spacing.hairline
              border.color: active ? popup.accent : popup.cardBorder
              implicitWidth: scLbl.implicitWidth + Style.space(12)
              implicitHeight: Style.space(22)
              PlainText {
                id: scLbl
                anchors.centerIn: parent
                text: modelData.label
                color: active ? popup.fg : popup.muted
                font.family: Style.font.family
                font.pixelSize: Math.max(8, Style.font.caption - 2)
                font.bold: active
              }
              MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: popup.draftScope = modelData.id
              }
            }
          }
          Item { Layout.fillWidth: true }
        }

        // Action Buttons row
        RowLayout {
          width: parent.width
          spacing: Style.space(6)

          Button {
            text: popup.busyAuth ? strings.t("setup.signingIn") : strings.t("setup.saveAndSignIn")
            fontSize: Style.font.caption
            bordered: true
            horizontalPadding: Style.space(10)
            verticalPadding: Style.space(3)
            foreground: popup.accent
            accent: popup.accent
            enabled: !popup.busyAuth && clientIdField.text.trim().length > 0 && clientSecretField.text.trim().length > 0
            onClicked: {
              var cid = clientIdField.text.trim()
              var csec = clientSecretField.text.trim()
              clientSecretField.text = ""
              popup.saveAndLoginRequested(cid, csec, popup.draftScope)
            }
          }

          Item { Layout.fillWidth: true }

          Button {
            visible: popup.loggedIn
            text: strings.t("action.logout")
            iconText: "󰍃"
            fontSize: Math.max(9, Style.font.caption - 1)
            bordered: true
            horizontalPadding: Style.space(7)
            verticalPadding: Style.space(2)
            foreground: popup.critCol
            accent: popup.critCol
            enabled: !popup.busyAuth
            onClicked: popup.logoutRequested()
          }
        }
      }
    }

    // ==================== TAB 1: WEEKLY MATCHUP ====================
    MatchupView {
      visible: !popup.showSetupDrawer && popup.activeTab === "matchup"
      width: parent.width
      strings: popup.strings
      league: popup.league
      scoreboard: popup.scoreboard
      myTeamKey: popup.myTeamKey
      selectedWeek: popup.selectedWeek
      loading: popup.loadingSnapshot
      fg: popup.fg
      muted: popup.muted
      accent: popup.accent
      okCol: popup.okCol
      warnCol: popup.warnCol
      critCol: popup.critCol
      cardBg: popup.cardBg
      cardBorder: popup.cardBorder
      onWeekRequested: function(w) { popup.weekRequested(w) }
    }

    // ==================== TAB 2: DAILY ROSTER ====================
    RosterView {
      visible: !popup.showSetupDrawer && popup.activeTab === "roster"
      width: parent.width
      strings: popup.strings
      roster: popup.roster
      rosterPositions: popup.league ? Model.toArray(popup.league.roster_positions) : []
      activeDate: popup.activeRosterDate
      canEdit: popup.effectiveCanEdit
      loading: popup.loadingRoster || popup.loadingSnapshot
      busyMove: popup.busyMove
      fg: popup.fg
      muted: popup.muted
      accent: popup.accent
      okCol: popup.okCol
      warnCol: popup.warnCol
      critCol: popup.critCol
      cardBg: popup.cardBg
      cardBorder: popup.cardBorder
      onDateRequested: function(d) { popup.rosterDateRequested(d) }
      onMoveConfirmed: function(d, pk, nm, slot) { popup.lineupMoveRequested(d, pk, nm, slot) }
    }

    // ==================== TAB 3: STANDINGS ====================
    StandingsView {
      visible: !popup.showSetupDrawer && popup.activeTab === "standings"
      width: parent.width
      strings: popup.strings
      league: popup.league
      standings: popup.standings
      loading: popup.loadingSnapshot
      fg: popup.fg
      muted: popup.muted
      accent: popup.accent
      okCol: popup.okCol
      critCol: popup.critCol
      cardBg: popup.cardBg
      cardBorder: popup.cardBorder
    }

    // ==================== TAB 4: FREE AGENTS & TRANSACTIONS ====================
    WaiversView {
      visible: !popup.showSetupDrawer && popup.activeTab === "waivers"
      width: parent.width
      strings: popup.strings
      freeAgents: popup.freeAgents
      transactions: popup.transactions
      rosterPlayers: popup.roster ? Model.toArray(popup.roster.players) : []
      usesFaab: Boolean(popup.league && popup.league.uses_faab)
      canEdit: popup.effectiveCanEdit
      loadingPlayers: popup.loadingPlayers
      busyTx: popup.busyMove
      fg: popup.fg
      muted: popup.muted
      accent: popup.accent
      okCol: popup.okCol
      warnCol: popup.warnCol
      critCol: popup.critCol
      cardBg: popup.cardBg
      cardBorder: popup.cardBorder
      onSearchRequested: function(st, pos, q) { popup.searchPlayersRequested(st, pos, q) }
      onAddDropConfirmed: function(ak, dk, bid, nm) { popup.addDropRequested(ak, dk, bid, nm) }
    }
  }
}
