import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "FantasyModel.js" as Model

// FantasyLens: Yahoo Fantasy Basketball cockpit for the Omarchy top bar.
BarWidget {
  id: root

  property bool popupOpen: false
  property string activeTab: "matchup" // "matchup" | "roster" | "standings" | "waivers"
  property bool setupOpen: false
  property bool demoMode: false
  property string previewBarDisplay: ""

  readonly property string barDisplayMode: previewBarDisplay || String(setting("barDisplay", "icon") || "icon")
  readonly property int refreshIntervalSec: Math.max(60, Math.min(900, Math.round(Number(setting("refreshIntervalSec", 120)) || 120)))
  readonly property bool readOnlyMode: setting("readOnlyMode", false) === true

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

  readonly property var demoData: demoMode ? Model.buildDemoState() : null
  readonly property bool effConfigured: (demoMode && demoData) ? demoData.configured : configured
  readonly property bool effLoggedIn: (demoMode && demoData) ? demoData.loggedIn : loggedIn
  readonly property bool effNeedsLeague: (demoMode && demoData) ? demoData.needsLeagueSelect : needsLeagueSelect
  readonly property bool effCanWrite: (demoMode && demoData) ? demoData.canWrite : canWrite
  readonly property var effLeague: (demoMode && demoData) ? demoData.league : league
  readonly property var effLeagues: (demoMode && demoData) ? demoData.leagues : leagues
  readonly property string effMyTeamKey: (demoMode && demoData) ? demoData.myTeamKey : myTeamKey
  readonly property var effScoreboard: (demoMode && demoData) ? demoData.scoreboard : scoreboard
  readonly property var effRoster: (demoMode && demoData) ? demoData.roster : roster
  readonly property var effStandings: (demoMode && demoData) ? demoData.standings : standings
  readonly property var effFreeAgents: (demoMode && demoData) ? demoData.freeAgents : freeAgents
  readonly property var effTransactions: (demoMode && demoData) ? demoData.transactions : transactions

  readonly property var myMatchupRaw: Model.findMyMatchup(effScoreboard, effMyTeamKey)
  readonly property var myMatchupAnalysis: Model.analyzeMatchup(myMatchupRaw, effLeague ? effLeague.scoring_type : "head", effMyTeamKey)
  readonly property string barState: Model.computeBarState(effConfigured, effLoggedIn, myMatchupAnalysis)
  readonly property bool showBarPill: barDisplayMode === "pill" && !vertical && effConfigured && effLoggedIn && Boolean(myMatchupAnalysis)

  readonly property string pluginDir: {
    var u = String(Qt.resolvedUrl("."))
    if (u.indexOf("file://") === 0) u = u.slice(7)
    return u.replace(/\/+$/, "")
  }
  readonly property string helperPath: pluginDir + "/helpers/fantasy_helper.py"

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  Commons.Translations {
    id: strings
    directory: Qt.resolvedUrl("i18n").toString()
  }

  function _showToast(msg, isErr) {
    toastText = Model.truncateText(msg, 150)
    toastIsError = Boolean(isErr)
    if (toastText) toastTimer.restart()
  }

  function _persistPatch(patch) {
    var next = Model.mergeInlineSettings(root.settings, patch)
    next.id = root.moduleName
    root.settings = next
    if (root.bar && root.bar.shell && typeof root.bar.shell.updateEntryInline === "function") {
      root.bar.shell.updateEntryInline(root.moduleName, next)
    }
  }

  function setBarDisplay(mode) {
    var next = mode === "pill" ? "pill" : "icon"
    if (demoMode) {
      previewBarDisplay = next
      return
    }
    _persistPatch({ barDisplay: next })
  }

  function openWebUrl(rawUrl, label) {
    var safe = Model.sanitizeWebUrl(rawUrl)
    if (!safe) return
    if (demoMode) {
      _showToast(strings.t("toast.opening").arg(label || safe), false)
      return
    }
    Quickshell.execDetached(["xdg-open", safe])
    _showToast(strings.t("toast.opening").arg(label || safe), false)
  }

  function open(tab) {
    if (tab) activeTab = tab
    popupOpen = true
    if (!demoMode) {
      if (!configured || !loggedIn || needsLeagueSelect) {
        setupOpen = true
        checkStatus()
      } else {
        refreshSnapshot(false)
        if (activeTab === "waivers" && freeAgents.length === 0) searchPlayers("FA", "", "")
      }
    }
  }

  function close() {
    popupOpen = false
  }

  function checkStatus() {
    if (demoMode || statusProc.running) return
    statusProc.buf = ""
    statusProc.command = ["python3", "-B", helperPath, "status"]
    statusProc.running = true
  }

  function refreshSnapshot(force) {
    if (demoMode || !loggedIn || busyAuth || snapshotProc.running) return
    loadingSnapshot = true
    snapshotProc.buf = ""
    var cmd = ["python3", "-B", helperPath, "snapshot", "--date", activeRosterDate]
    if (selectedWeek > 0) {
      cmd.push("--week")
      cmd.push(String(selectedWeek))
    }
    if (force) cmd.push("--force")
    snapshotProc.command = cmd
    snapshotProc.running = true
    snapshotWatchdog.restart()
  }

  function fetchRosterForDate(isoDate) {
    root.activeRosterDate = isoDate
    if (demoMode || !loggedIn) return
    if (rosterProc.running) rosterProc.running = false
    loadingRoster = true
    rosterProc.buf = ""
    rosterProc.command = ["python3", "-B", helperPath, "roster", "--date", isoDate]
    rosterProc.running = true
    rosterWatchdog.restart()
  }

  function searchPlayers(status, position, query) {
    if (demoMode || !loggedIn) return
    if (playersProc.running) playersProc.running = false
    loadingPlayers = true
    playersProc.buf = ""
    var cmd = ["python3", "-B", helperPath, "players", "--status", status || "FA"]
    if (position) { cmd.push("--position"); cmd.push(position) }
    if (query) { cmd.push("--query"); cmd.push(query) }
    playersProc.command = cmd
    playersProc.running = true
    playersWatchdog.restart()
  }

  function saveAppAndLogin(clientId, clientSecret, scope) {
    if (demoMode || saveAppProc.running || authUrlProc.running || exchangeProc.running) return
    busyAuth = true
    lastError = ""
    saveAppProc.buf = ""
    saveAppProc.payload = JSON.stringify({
      client_id: clientId,
      client_secret: clientSecret,
      scope: scope || "fspt-w"
    }) + "\n"
    saveAppProc.stdinEnabled = true
    saveAppProc.command = ["python3", "-B", helperPath, "save-app"]
    saveAppProc.running = true
  }

  function startOAuthLogin() {
    if (demoMode || authUrlProc.running) return
    lastError = ""
    authUrlProc.buf = ""
    authUrlProc.command = ["python3", "-B", helperPath, "auth-url"]
    authUrlProc.running = true
  }

  function submitAuthCode(code) {
    var clean = String(code || "").trim()
    if (demoMode || !clean || exchangeProc.running) return
    busyAuth = true
    lastError = ""
    exchangeProc.buf = ""
    exchangeProc.payload = JSON.stringify({ code: clean }) + "\n"
    exchangeProc.stdinEnabled = true
    exchangeProc.command = ["python3", "-B", helperPath, "exchange-code"]
    exchangeProc.running = true
  }

  function runLogout() {
    if (demoMode || logoutProc.running) return
    busyAuth = true
    logoutProc.buf = ""
    logoutProc.command = ["python3", "-B", helperPath, "logout"]
    logoutProc.running = true
  }

  function selectLeague(leagueKey) {
    if (demoMode || selectLeagueProc.running) return
    selectLeagueProc.buf = ""
    selectLeagueProc.payload = JSON.stringify({ league_key: leagueKey }) + "\n"
    selectLeagueProc.stdinEnabled = true
    selectLeagueProc.command = ["python3", "-B", helperPath, "select-league"]
    selectLeagueProc.running = true
  }

  function applyLineupMove(isoDate, playerKey, playerName, targetSlot) {
    if (demoMode) {
      _showToast(strings.t("toast.moveDone").arg(playerName).arg(targetSlot), false)
      return
    }
    if (readOnlyMode || !canWrite || moveProc.running) return
    busyMove = true
    moveProc.buf = ""
    moveProc.actionLabel = strings.t("toast.moveDone").arg(playerName).arg(targetSlot)
    moveProc.payload = JSON.stringify({
      date: isoDate,
      moves: [{ player_key: playerKey, position: targetSlot }]
    }) + "\n"
    moveProc.stdinEnabled = true
    moveProc.command = ["python3", "-B", helperPath, "set-lineup"]
    moveProc.running = true
  }

  function applyAddDrop(addKey, dropKey, faabBid, addName) {
    if (demoMode) {
      _showToast(strings.t("toast.addDone").arg(addName), false)
      return
    }
    if (readOnlyMode || !canWrite || addDropProc.running) return
    busyMove = true
    addDropProc.buf = ""
    addDropProc.playerName = addName
    var body = { add_player_key: addKey }
    if (dropKey) body.drop_player_key = dropKey
    if (faabBid !== "" && faabBid !== undefined && faabBid !== null) body.faab_bid = Number(faabBid)
    addDropProc.payload = JSON.stringify(body) + "\n"
    addDropProc.stdinEnabled = true
    addDropProc.command = ["python3", "-B", helperPath, "add-drop"]
    addDropProc.running = true
  }

  function requestPaste(targetField) {
    if (demoMode || pasteProc.running) return
    pasteProc.targetField = targetField
    pasteProc.buf = ""
    pasteProc.command = ["python3", "-B", helperPath, "paste"]
    pasteProc.running = true
  }

  function copyRedirectUri(rawUri) {
    var safe = Model.sanitizeLoopbackRedirect(rawUri)
    if (!demoMode) {
      Quickshell.execDetached(["wl-copy", "--", safe])
    }
    _showToast(strings.t("toast.copiedRedirect"), false)
  }

  Component.onCompleted: {
    if (!demoMode) checkStatus()
  }

  Component.onDestruction: {
    snapshotWatchdog.stop()
    rosterWatchdog.stop()
    playersWatchdog.stop()
    if (statusProc.running) statusProc.running = false
    if (snapshotProc.running) snapshotProc.running = false
    if (rosterProc.running) rosterProc.running = false
    if (playersProc.running) playersProc.running = false
    if (authUrlProc.running) authUrlProc.running = false
    if (exchangeProc.running) { exchangeProc.payload = ""; exchangeProc.stdinEnabled = false; exchangeProc.running = false }
    if (logoutProc.running) logoutProc.running = false
    if (pasteProc.running) pasteProc.running = false
    if (saveAppProc.running) { saveAppProc.payload = ""; saveAppProc.stdinEnabled = false; saveAppProc.running = false }
    if (selectLeagueProc.running) { selectLeagueProc.payload = ""; selectLeagueProc.stdinEnabled = false; selectLeagueProc.running = false }
    if (moveProc.running) { moveProc.payload = ""; moveProc.stdinEnabled = false; moveProc.running = false }
    if (addDropProc.running) { addDropProc.payload = ""; addDropProc.stdinEnabled = false; addDropProc.running = false }
  }

  Timer {
    id: pollTimer
    interval: root.refreshIntervalSec * 1000
    repeat: true
    running: !root.demoMode && root.loggedIn && !root.needsLeagueSelect
    onTriggered: root.refreshSnapshot(false)
  }

  Timer {
    id: snapshotWatchdog
    interval: 22000
    repeat: false
    onTriggered: {
      if (snapshotProc.running) {
        snapshotProc.running = false
        root.loadingSnapshot = false
        root.lastError = strings.t("error.requestFailed")
      }
    }
  }

  Timer {
    id: rosterWatchdog
    interval: 15000
    repeat: false
    onTriggered: {
      if (rosterProc.running) {
        rosterProc.running = false
        root.loadingRoster = false
      }
    }
  }

  Timer {
    id: playersWatchdog
    interval: 15000
    repeat: false
    onTriggered: {
      if (playersProc.running) {
        playersProc.running = false
        root.loadingPlayers = false
      }
    }
  }

  Timer {
    id: toastTimer
    interval: 4000
    repeat: false
    onTriggered: { root.toastText = ""; root.toastIsError = false }
  }

  // ==================== HELPER PROCESSES ====================
  Process {
    id: statusProc
    property string buf: ""
    stdout: SplitParser { splitMarker: ""; onRead: function(c) { statusProc.buf += c } }
    onExited: function(code) {
      var raw = statusProc.buf.trim()
      statusProc.buf = ""
      if (code === 0 && raw) {
        try {
          var d = JSON.parse(raw)
          if (d && d.ok) {
            root.configured = Boolean(d.configured)
            root.loggedIn = Boolean(d.loggedIn)
            root.canWrite = Boolean(d.canWrite)
            root.authScope = String(d.scope || "fspt-w")
            root.redirectUri = String(d.redirectUri || "https://127.0.0.1:8765/callback")
            root.clientIdHint = String(d.clientIdHint || "")
            root.selectedLeagueKey = String(d.leagueKey || "")
            if (root.loggedIn) root.refreshSnapshot(false)
          }
        } catch (e) {}
      }
    }
  }

  Process {
    id: snapshotProc
    property string buf: ""
    stdout: SplitParser { splitMarker: ""; onRead: function(c) { snapshotProc.buf += c } }
    onExited: function(code) {
      if (snapshotProc.running) return
      snapshotWatchdog.stop()
      root.loadingSnapshot = false
      var raw = snapshotProc.buf.trim()
      snapshotProc.buf = ""
      if (raw) {
        try {
          var d = JSON.parse(raw)
          if (code === 0 && d && d.ok) {
            root.configured = Boolean(d.configured)
            root.loggedIn = Boolean(d.loggedIn)
            root.needsLeagueSelect = Boolean(d.needsLeagueSelect)
            root.canWrite = Boolean(d.canWrite)
            if (Array.isArray(d.leagues)) root.leagues = d.leagues
            if (d.needsLeagueSelect) {
              root.setupOpen = true
              root.lastError = ""
              return
            }
            root.league = d.league || null
            if (d.league && d.league.league_key) root.selectedLeagueKey = String(d.league.league_key)
            root.myTeamKey = String(d.myTeamKey || "")
            root.standings = d.standings || []
            root.scoreboard = d.scoreboard || null
            root.roster = d.roster || null
            root.transactions = d.transactions || []
            root.lastError = ""
            return
          }
          if (d && d.error) {
            root.lastError = Model.truncateText(d.error, 150)
            return
          }
        } catch (e) {}
      }
      root.lastError = strings.t("error.requestFailed")
    }
  }

  Process {
    id: rosterProc
    property string buf: ""
    stdout: SplitParser { splitMarker: ""; onRead: function(c) { rosterProc.buf += c } }
    onExited: function(code) {
      if (rosterProc.running) return
      rosterWatchdog.stop()
      root.loadingRoster = false
      var raw = rosterProc.buf.trim()
      rosterProc.buf = ""
      if (raw) {
        try {
          var d = JSON.parse(raw)
          if (code === 0 && d && d.ok && d.roster) {
            root.roster = d.roster
            root.lastError = ""
            return
          }
          if (d && d.error) { root._showToast(d.error, true); return }
        } catch (e) {}
      }
    }
  }

  Process {
    id: playersProc
    property string buf: ""
    stdout: SplitParser { splitMarker: ""; onRead: function(c) { playersProc.buf += c } }
    onExited: function(code) {
      if (playersProc.running) return
      playersWatchdog.stop()
      root.loadingPlayers = false
      var raw = playersProc.buf.trim()
      playersProc.buf = ""
      if (raw) {
        try {
          var d = JSON.parse(raw)
          if (code === 0 && d && d.ok) {
            root.freeAgents = d.players || []
            return
          }
          if (d && d.error) { root._showToast(d.error, true); return }
        } catch (e) {}
      }
    }
  }

  Process {
    id: saveAppProc
    property string buf: ""
    property string payload: ""
    onRunningChanged: {
      if (running && payload) {
        write(payload)
        stdinEnabled = false
        payload = ""
      }
    }
    stdout: SplitParser { splitMarker: ""; onRead: function(c) { saveAppProc.buf += c } }
    onExited: function(code) {
      root.busyAuth = false
      var raw = saveAppProc.buf.trim()
      saveAppProc.buf = ""
      if (raw) {
        try {
          var d = JSON.parse(raw)
          if (code === 0 && d && d.ok) {
            root.configured = true
            root.canWrite = Boolean(d.canWrite)
            root.authScope = String(d.scope || "fspt-w")
            root.clientIdHint = String(d.clientIdHint || "")
            if (d.authorizeUrl) {
              var safe = Model.sanitizeWebUrl(d.authorizeUrl)
              if (safe && safe.indexOf("https://api.login.yahoo.com/oauth2/request_auth?") === 0) {
                Quickshell.execDetached(["xdg-open", safe])
                root._showToast(strings.t("toast.loginOpened"), false)
              }
            }
            return
          }
          if (d && d.error) {
            root.lastError = Model.truncateText(d.error, 150)
            return
          }
        } catch (e) {}
      }
      root.lastError = strings.t("error.saveFailed")
    }
  }

  Process {
    id: authUrlProc
    property string buf: ""
    stdout: SplitParser { splitMarker: ""; onRead: function(c) { authUrlProc.buf += c } }
    onExited: function(code) {
      var raw = authUrlProc.buf.trim()
      authUrlProc.buf = ""
      if (code === 0 && raw) {
        try {
          var d = JSON.parse(raw)
          if (d && d.ok && d.url) {
            var safe = Model.sanitizeWebUrl(d.url)
            if (safe && safe.indexOf("https://api.login.yahoo.com/oauth2/request_auth?") === 0) {
              Quickshell.execDetached(["xdg-open", safe])
              root._showToast(strings.t("toast.loginOpened"), false)
              return
            }
          }
          if (d && d.error) { root.lastError = Model.truncateText(d.error, 150); return }
        } catch (e) {}
      }
      root.lastError = strings.t("error.loginFailed")
    }
  }

  Process {
    id: exchangeProc
    property string buf: ""
    property string payload: ""
    onRunningChanged: {
      if (running && payload) {
        write(payload)
        stdinEnabled = false
        payload = ""
      }
    }
    stdout: SplitParser { splitMarker: ""; onRead: function(c) { exchangeProc.buf += c } }
    onExited: function(code) {
      root.busyAuth = false
      var raw = exchangeProc.buf.trim()
      exchangeProc.buf = ""
      if (raw) {
        try {
          var d = JSON.parse(raw)
          if (code === 0 && d && d.ok && d.loggedIn) {
            root.loggedIn = true
            root.canWrite = Boolean(d.canWrite)
            root.setupOpen = false
            root.lastError = ""
            root._showToast(strings.t("toast.signedIn"), false)
            root.refreshSnapshot(true)
            return
          }
          if (d && d.error) {
            root.lastError = Model.truncateText(d.error, 150)
            return
          }
        } catch (e) {}
      }
      root.lastError = strings.t("error.loginFailed")
    }
  }

  Process {
    id: logoutProc
    property string buf: ""
    stdout: SplitParser { splitMarker: ""; onRead: function(c) { logoutProc.buf += c } }
    onExited: function() {
      root.busyAuth = false
      logoutProc.buf = ""
      root.loggedIn = false
      root.league = null
      root.scoreboard = null
      root.roster = null
      root.standings = []
      root.freeAgents = []
      root.transactions = []
      root.setupOpen = true
      root._showToast(strings.t("toast.signedOut"), false)
    }
  }

  Process {
    id: selectLeagueProc
    property string buf: ""
    property string payload: ""
    onRunningChanged: {
      if (running && payload) {
        write(payload)
        stdinEnabled = false
        payload = ""
      }
    }
    stdout: SplitParser { splitMarker: ""; onRead: function(c) { selectLeagueProc.buf += c } }
    onExited: function(code) {
      var raw = selectLeagueProc.buf.trim()
      selectLeagueProc.buf = ""
      if (code === 0 && raw) {
        try {
          var d = JSON.parse(raw)
          if (d && d.ok) {
            root.selectedLeagueKey = String(d.leagueKey || "")
            root.needsLeagueSelect = false
            root.setupOpen = false
            root.selectedWeek = 0
            root.refreshSnapshot(true)
            return
          }
          if (d && d.error) { root._showToast(d.error, true); return }
        } catch (e) {}
      }
    }
  }

  Process {
    id: moveProc
    property string buf: ""
    property string payload: ""
    property string actionLabel: ""
    onRunningChanged: {
      if (running && payload) {
        write(payload)
        stdinEnabled = false
        payload = ""
      }
    }
    stdout: SplitParser { splitMarker: ""; onRead: function(c) { moveProc.buf += c } }
    onExited: function(code) {
      root.busyMove = false
      var raw = moveProc.buf.trim()
      moveProc.buf = ""
      if (code === 0 && raw) {
        try {
          var d = JSON.parse(raw)
          if (d && d.ok && d.roster) {
            root.roster = d.roster
            root._showToast(moveProc.actionLabel, false)
            return
          }
          if (d && d.error) { root._showToast(d.error, true); return }
        } catch (e) {}
      }
      root._showToast(strings.t("error.moveFailed"), true)
    }
  }

  Process {
    id: addDropProc
    property string buf: ""
    property string payload: ""
    property string playerName: ""
    onRunningChanged: {
      if (running && payload) {
        write(payload)
        stdinEnabled = false
        payload = ""
      }
    }
    stdout: SplitParser { splitMarker: ""; onRead: function(c) { addDropProc.buf += c } }
    onExited: function(code) {
      root.busyMove = false
      var raw = addDropProc.buf.trim()
      addDropProc.buf = ""
      if (code === 0 && raw) {
        try {
          var d = JSON.parse(raw)
          if (d && d.ok) {
            root._showToast(strings.t("toast.addDone").arg(addDropProc.playerName), false)
            root.refreshSnapshot(true)
            return
          }
          if (d && d.error) { root._showToast(d.error, true); return }
        } catch (e) {}
      }
      root._showToast(strings.t("error.txFailed"), true)
    }
  }

  Process {
    id: pasteProc
    property string buf: ""
    property string targetField: ""
    stdout: SplitParser { splitMarker: ""; onRead: function(c) { pasteProc.buf += c } }
    onExited: function(code) {
      var raw = pasteProc.buf.trim()
      pasteProc.buf = ""
      if (code === 0 && raw) {
        try {
          var d = JSON.parse(raw)
          if (d && d.ok && d.text) {
            if (pasteProc.targetField === "clientId") panel.pastedClientId = String(d.text)
            else if (pasteProc.targetField === "clientSecret") panel.pastedClientSecret = String(d.text)
            else if (pasteProc.targetField === "authCode") panel.pastedAuthCode = String(d.text)
            panel.pasteCounter = panel.pasteCounter + 1
            return
          }
          if (d && d.error) root._showToast(d.error, true)
        } catch (e) {}
      }
    }
  }

  // ==================== BAR BUTTON ====================
  WidgetButton {
    id: button
    bar: root.bar
    text: ""
    labelVisible: false
    hasVisualContent: true
    active: root.popupOpen
    fixedWidth: root.vertical ? -1 : Math.ceil(barContent.implicitWidth + (root.showBarPill ? Style.spaceReal(12) : Style.spaceReal(9)))
    fixedHeight: root.vertical ? Math.ceil(barContent.implicitHeight + Style.spaceReal(7)) : -1
    tooltipText: {
      if (!root.effConfigured || !root.effLoggedIn) {
        return Model.neutralizeMarkup(strings.t("tooltip.unconfigured"))
      }
      if (root.myMatchupAnalysis) {
        var m = root.myMatchupAnalysis
        var line = strings.t("tooltip.matchup")
          .arg(m.myTeam ? m.myTeam.name : "")
          .arg(m.pillScore)
          .arg(m.oppTeam ? m.oppTeam.name : "")
        return Model.neutralizeMarkup(line + "\n" + strings.t("tooltip.hint"))
      }
      return Model.neutralizeMarkup(strings.t("plugin.name") + "\n" + strings.t("tooltip.hint"))
    }

    onPressed: function(mouseButton) {
      if (mouseButton === Qt.RightButton) {
        if (root.popupOpen && root.activeTab === "roster") root.close()
        else root.open("roster")
      } else if (mouseButton === Qt.MiddleButton) {
        root.refreshSnapshot(true)
      } else {
        if (root.popupOpen) root.close()
        else root.open("matchup")
      }
    }

    Item {
      id: barContent
      anchors.centerIn: parent
      implicitWidth: root.showBarPill ? fPill.implicitWidth : barIcon.width
      implicitHeight: root.showBarPill ? fPill.implicitHeight : barIcon.height

      readonly property color stateCol: {
        if (root.barState === "winning") return "#34d399"
        if (root.barState === "trailing") return "#f87171"
        if (root.barState === "tied") return Commons.Color.accent
        return root.bar ? root.bar.barForeground : Commons.Color.foreground
      }

      FantasyLensIcon {
        id: barIcon
        visible: !root.showBarPill
        anchors.centerIn: parent
        width: Math.max(15, Math.round(Style.font.body + 2))
        height: width
        iconColor: barContent.stateCol
      }

      Rectangle {
        id: fPill
        visible: root.showBarPill
        anchors.centerIn: parent
        radius: Math.min(Style.cornerRadius > 0 ? Style.cornerRadius : Style.space(4), Style.space(6))
        color: Qt.rgba(barContent.stateCol.r, barContent.stateCol.g, barContent.stateCol.b, 0.16)
        border.width: Style.spacing.hairline
        border.color: Qt.rgba(barContent.stateCol.r, barContent.stateCol.g, barContent.stateCol.b, 0.55)
        implicitWidth: pillRow.implicitWidth + Style.space(10)
        implicitHeight: Style.space(20)

        Row {
          id: pillRow
          anchors.centerIn: parent
          spacing: Style.space(4)

          FantasyLensIcon {
            width: Math.max(13, Math.round(Style.font.bodySmall + 2))
            height: width
            iconColor: barContent.stateCol
            anchors.verticalCenter: parent.verticalCenter
          }

          PlainText {
            text: {
              if (!root.myMatchupAnalysis) return "YFB"
              var m = root.myMatchupAnalysis
              var pref = m.leadState === "winning" ? "W " : (m.leadState === "trailing" ? "L " : "")
              return pref + m.pillScore
            }
            color: root.bar ? root.bar.barForeground : Commons.Color.foreground
            font.family: root.bar ? root.bar.fontFamily : Style.font.family
            font.pixelSize: Math.max(10, Math.round(Style.font.bodySmall))
            font.bold: true
            anchors.verticalCenter: parent.verticalCenter
          }
        }
      }
    }
  }

  // ==================== 4-TAB KEYBOARD DASHBOARD PANEL ====================
  KeyboardPanel {
    id: popup
    anchorItem: root
    bar: root.bar
    owner: root
    open: root.popupOpen
    focusTarget: panel.defaultFocusTarget
    contentWidth: popup.fittedContentWidth(Style.space(616))
    contentHeight: popup.fittedContentHeight(panel.implicitHeight)

    FantasyPanelContent {
      id: panel
      width: parent.width
      open: root.popupOpen
      strings: strings
      activeTab: root.activeTab
      setupOpen: root.setupOpen
      barDisplayMode: root.barDisplayMode
      readOnlyMode: root.readOnlyMode

      configured: root.effConfigured
      loggedIn: root.effLoggedIn
      needsLeagueSelect: root.effNeedsLeague
      canWrite: root.effCanWrite
      authScope: root.authScope
      redirectUri: root.redirectUri
      clientIdHint: root.clientIdHint
      selectedLeagueKey: root.selectedLeagueKey

      league: root.effLeague
      leagues: root.effLeagues
      myTeamKey: root.effMyTeamKey
      scoreboard: root.effScoreboard
      roster: root.effRoster
      standings: root.effStandings
      freeAgents: root.effFreeAgents
      transactions: root.effTransactions

      selectedWeek: root.selectedWeek
      activeRosterDate: root.activeRosterDate

      loadingSnapshot: root.loadingSnapshot
      loadingRoster: root.loadingRoster
      loadingPlayers: root.loadingPlayers
      busyAuth: root.busyAuth
      busyMove: root.busyMove
      lastError: root.lastError
      toastText: root.toastText
      toastIsError: root.toastIsError

      onTabSelected: function(tab) {
        root.activeTab = tab
        root.setupOpen = false
        if (tab === "waivers" && root.freeAgents.length === 0 && !root.demoMode) {
          root.searchPlayers("FA", "", "")
        }
      }
      onSetupToggled: function() { root.setupOpen = !root.setupOpen }
      onBarDisplayChanged: function(mode) { root.setBarDisplay(mode) }
      onCloseRequested: root.close()
      onRefreshRequested: root.refreshSnapshot(true)
      onOpenWebRequested: function(u, lbl) { root.openWebUrl(u, lbl) }
      onSaveAndLoginRequested: function(cid, csec, sc) { root.saveAppAndLogin(cid, csec, sc) }
      onLoginOnlyRequested: function() { root.startOAuthLogin() }
      onVerifyCodeRequested: function(c) { root.submitAuthCode(c) }
      onLogoutRequested: function() { root.runLogout() }
      onSelectLeagueRequested: function(lk) { root.selectLeague(lk) }
      onWeekRequested: function(w) {
        root.selectedWeek = w
        root.refreshSnapshot(false)
      }
      onRosterDateRequested: function(d) { root.fetchRosterForDate(d) }
      onLineupMoveRequested: function(d, pk, nm, sl) { root.applyLineupMove(d, pk, nm, sl) }
      onSearchPlayersRequested: function(st, pos, q) { root.searchPlayers(st, pos, q) }
      onAddDropRequested: function(ak, dk, bid, nm) { root.applyAddDrop(ak, dk, bid, nm) }
      onPasteRequested: function(field) { root.requestPaste(field) }
      onCopyRedirectRequested: function(uri) { root.copyRedirectUri(uri) }
    }
  }
}
