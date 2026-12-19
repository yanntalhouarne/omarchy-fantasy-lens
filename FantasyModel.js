.pragma library

var ALLOWED_WEB_HOSTS = {
  "basketball.fantasysports.yahoo.com": true,
  "fantasysports.yahoo.com": true,
  "developer.yahoo.com": true,
  "api.login.yahoo.com": true
}

var YAHOO_CONSOLE_URL = "https://developer.yahoo.com/apps/create/"
var YAHOO_FANTASY_HOME = "https://basketball.fantasysports.yahoo.com/"

var SLOT_ORDER = {
  "PG": 1, "SG": 2, "G": 3, "SF": 4, "PF": 5, "F": 6,
  "C": 7, "Util": 8, "UTIL": 8, "BN": 20, "IL": 30, "IL+": 31
}

var POSITION_FILTERS = ["All", "PG", "SG", "SF", "PF", "C"]

function toArray(val) {
  if (!val) return []
  if (Array.isArray(val)) return val
  if (typeof val.length === "number") {
    var out = []
    for (var i = 0; i < val.length; i++) out.push(val[i])
    return out
  }
  return []
}

function truncateText(text, maxLen) {
  var s = String(text === undefined || text === null ? "" : text).replace(/\s+/g, " ").trim()
  var lim = Math.max(8, Number(maxLen) || 80)
  if (s.length > lim) return s.slice(0, lim - 1) + "…"
  return s
}

function neutralizeMarkup(text) {
  return String(text === undefined || text === null ? "" : text)
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
}

function mergeInlineSettings(current, patch) {
  var next = {}
  if (current && typeof current === "object") {
    var ks = Object.keys(current)
    for (var i = 0; i < ks.length; i++) next[ks[i]] = current[ks[i]]
  }
  if (patch && typeof patch === "object") {
    var pk = Object.keys(patch)
    for (var j = 0; j < pk.length; j++) next[pk[j]] = patch[pk[j]]
  }
  return next
}

function sanitizeLoopbackRedirect(rawUri) {
  var s = String(rawUri || "").trim()
  if (/^https:\/\/(?:127\.0\.0\.1|localhost):[0-9]{4,5}\/callback$/.test(s)) return s
  return "https://127.0.0.1:8765/callback"
}

function sanitizeWebUrl(rawUrl) {
  var s = String(rawUrl || "").trim()
  if (!s || s.length > 512) return ""
  if (/[\x00-\x1f\x7f\s"'<>`\\;|$]/.test(s)) return ""
  var m = /^https:\/\/([^\/:?#@]+)(?:[:\/?#]|$)/i.exec(s)
  if (!m) return ""
  var host = m[1].toLowerCase()
  if (!ALLOWED_WEB_HOSTS[host]) return ""
  // Block userinfo smuggling
  var authEnd = s.indexOf("/", 8)
  var authority = authEnd === -1 ? s.slice(8) : s.slice(8, authEnd)
  if (authority.indexOf("@") !== -1) return ""
  return s
}

function todayIso() {
  var d = new Date()
  var y = d.getFullYear()
  var m = d.getMonth() + 1
  var day = d.getDate()
  return String(y) + "-" + (m < 10 ? "0" : "") + String(m) + "-" + (day < 10 ? "0" : "") + String(day)
}

function shiftIsoDate(isoStr, deltaDays) {
  var m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(String(isoStr || "").trim())
  var d = m ? new Date(Number(m[1]), Number(m[2]) - 1, Number(m[3])) : new Date()
  d.setDate(d.getDate() + (Number(deltaDays) || 0))
  var y = d.getFullYear()
  var mo = d.getMonth() + 1
  var day = d.getDate()
  return String(y) + "-" + (mo < 10 ? "0" : "") + String(mo) + "-" + (day < 10 ? "0" : "") + String(day)
}

function formatRosterDateLabel(isoStr) {
  var s = String(isoStr || "").trim()
  if (!s) return ""
  var m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(s)
  if (!m) return s
  var months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
  var days = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
  var d = new Date(Number(m[1]), Number(m[2]) - 1, Number(m[3]))
  var shortDt = months[d.getMonth()] + " " + d.getDate()
  var today = todayIso()
  if (s === today) return "Today · " + shortDt
  if (s === shiftIsoDate(today, 1)) return "Tomorrow · " + shortDt
  if (s === shiftIsoDate(today, -1)) return "Yesterday · " + shortDt
  return days[d.getDay()] + ", " + shortDt
}

function _parseStatNum(val) {
  var s = String(val === undefined || val === null ? "" : val).trim()
  if (!s || s === "-") return null
  var n = Number(s)
  return isNaN(n) ? null : n
}

function findMyMatchup(scoreboard, myTeamKey) {
  if (!scoreboard) return null
  var list = toArray(scoreboard.matchups)
  for (var i = 0; i < list.length; i++) {
    var m = list[i]
    var ts = toArray(m && m.teams)
    for (var j = 0; j < ts.length; j++) {
      if ((myTeamKey && ts[j].team_key === myTeamKey) || ts[j].is_mine) {
        return m
      }
    }
  }
  return list.length > 0 ? list[0] : null
}

function analyzeMatchup(matchup, scoringType, myTeamKey) {
  if (!matchup) return null
  var ts = toArray(matchup.teams)
  if (ts.length < 2) return null

  var mine = ts[0]
  var opp = ts[1]
  if ((myTeamKey && ts[1].team_key === myTeamKey) || (ts[1].is_mine && !ts[0].is_mine)) {
    mine = ts[1]
    opp = ts[0]
  }

  var myStats = toArray(mine.stats)
  var oppStats = toArray(opp.stats)
  var isPoints = String(scoringType || "").toLowerCase().indexOf("point") !== -1 || (myStats.length === 0 && oppStats.length === 0)

  var oppById = {}
  for (var i = 0; i < oppStats.length; i++) {
    oppById[String(oppStats[i].stat_id || oppStats[i].stat)] = oppStats[i]
  }

  var categories = []
  var myWins = 0
  var oppWins = 0
  var ties = 0

  if (!isPoints && myStats.length > 0) {
    for (var j = 0; j < myStats.length; j++) {
      var ms = myStats[j]
      var key = String(ms.stat_id || ms.stat)
      var os = oppById[key] || {}
      var mv = _parseStatNum(ms.value)
      var ov = _parseStatNum(os.value)
      var low = Boolean(ms.lowerBetter)
      var winner = "tie"
      if (mv !== null && ov !== null && mv !== ov) {
        if (low) winner = mv < ov ? "mine" : "opp"
        else winner = mv > ov ? "mine" : "opp"
      }
      if (winner === "mine") myWins++
      else if (winner === "opp") oppWins++
      else ties++

      var a = Math.max(0, mv || 0)
      var b = Math.max(0, ov || 0)
      var myPct = (a + b > 0) ? Math.max(0.08, Math.min(0.92, a / (a + b))) : 0.5
      categories.push({
        label: String(ms.stat || key),
        myVal: String(ms.value || "-"),
        oppVal: String(os.value || "-"),
        winner: winner,
        lowerBetter: low,
        myPct: myPct,
        oppPct: 1.0 - myPct
      })
    }
  }

  var myScoreStr = ""
  var oppScoreStr = ""
  var leadState = "tied"
  var pillScore = ""

  if (isPoints) {
    var mp = Number(mine.points) || 0
    var op = Number(opp.points) || 0
    myScoreStr = String(mp)
    oppScoreStr = String(op)
    leadState = mp > op ? "winning" : (mp < op ? "trailing" : "tied")
    pillScore = String(Math.round(mp)) + "-" + String(Math.round(op))
  } else {
    myScoreStr = String(myWins)
    oppScoreStr = String(oppWins)
    leadState = myWins > oppWins ? "winning" : (myWins < oppWins ? "trailing" : "tied")
    pillScore = String(myWins) + "-" + String(oppWins) + (ties > 0 ? ("-" + String(ties)) : "")
  }

  return {
    week: Number(matchup.week) || 1,
    status: String(matchup.status || "midevent"),
    isPoints: isPoints,
    myTeam: mine,
    oppTeam: opp,
    myScoreStr: myScoreStr,
    oppScoreStr: oppScoreStr,
    myWins: myWins,
    oppWins: oppWins,
    ties: ties,
    leadState: leadState,
    pillScore: pillScore,
    categories: categories
  }
}

function isBenchSlot(slot) {
  var s = String(slot || "").toUpperCase()
  return s === "BN" || s === "IL" || s === "IL+"
}

function sortRosterPlayers(players) {
  var list = toArray(players).slice()
  list.sort(function(a, b) {
    var ra = SLOT_ORDER[String(a.selected_position || "BN")] || 15
    var rb = SLOT_ORDER[String(b.selected_position || "BN")] || 15
    if (ra !== rb) return ra - rb
    return String(a.name || "").localeCompare(String(b.name || ""))
  })
  return list
}

function eligibleTargetSlots(player, rosterPositions) {
  if (!player) return []
  var cur = String(player.selected_position || "")
  var elig = toArray(player.positions)
  var leagueSlots = {}
  var rp = toArray(rosterPositions)
  if (rp.length > 0) {
    for (var i = 0; i < rp.length; i++) {
      if (rp[i] && rp[i].position) leagueSlots[String(rp[i].position)] = true
    }
  } else {
    var defSlots = ["PG", "SG", "G", "SF", "PF", "F", "C", "Util", "BN", "IL"]
    for (var d = 0; d < defSlots.length; d++) leagueSlots[defSlots[d]] = true
  }

  var out = []
  function pushIfValid(slot) {
    if (!slot || slot === cur) return
    if (!leagueSlots[slot]) return
    if (out.indexOf(slot) === -1) out.push(slot)
  }

  for (var e = 0; e < elig.length; e++) {
    var pos = String(elig[e])
    pushIfValid(pos)
    if (pos === "PG" || pos === "SG") pushIfValid("G")
    if (pos === "SF" || pos === "PF") pushIfValid("F")
  }
  pushIfValid("Util")
  pushIfValid("BN")

  var st = String(player.status || "").toUpperCase()
  if (st === "INJ" || st === "O" || st === "OUT" || st === "IL" || st === "IL+") {
    pushIfValid("IL")
    pushIfValid("IL+")
  } else if (st === "GTD") {
    pushIfValid("IL+")
  }
  return out
}

function isInjuryStatus(status) {
  var s = String(status || "").trim().toUpperCase()
  return s === "INJ" || s === "O" || s === "OUT" || s === "GTD" || s === "DTD" || s === "SUSP"
}

function computeBarState(configured, loggedIn, analysis) {
  if (!configured || !loggedIn) return "unconfigured"
  if (!analysis) return "idle"
  return analysis.leadState || "tied"
}

function buildDemoState() {
  var today = todayIso()
  return {
    ok: true,
    configured: true,
    loggedIn: true,
    needsLeagueSelect: false,
    canWrite: true,
    myTeamKey: "454.l.88214.t.3",
    league: {
      league_key: "454.l.88214",
      name: "Miami Vice Hoops",
      season: "2026",
      scoring_type: "head",
      num_teams: 12,
      current_week: 9,
      start_week: 1,
      end_week: 22,
      uses_faab: true,
      url: "https://basketball.fantasysports.yahoo.com/nba/88214",
      roster_positions: [
        { position: "PG", count: 1 },
        { position: "SG", count: 1 },
        { position: "G", count: 1 },
        { position: "SF", count: 1 },
        { position: "PF", count: 1 },
        { position: "F", count: 1 },
        { position: "C", count: 2 },
        { position: "Util", count: 2 },
        { position: "BN", count: 3 },
        { position: "IL", count: 2 }
      ]
    },
    leagues: [
      { league_key: "454.l.88214", name: "Miami Vice Hoops", season: "2026", num_teams: 12, scoring_type: "head", current_week: 9 }
    ],
    scoreboard: {
      week: 9,
      matchups: [
        {
          week: 9,
          status: "midevent",
          teams: [
            {
              team_key: "454.l.88214.t.3",
              name: "Heat Checkers",
              manager: "Yann",
              is_mine: true,
              rank: 2,
              record: "6-2",
              stats: [
                { stat_id: "5", stat: "FG%", value: ".498", lowerBetter: false },
                { stat_id: "8", stat: "FT%", value: ".824", lowerBetter: false },
                { stat_id: "10", stat: "3PTM", value: "58", lowerBetter: false },
                { stat_id: "12", stat: "PTS", value: "512", lowerBetter: false },
                { stat_id: "15", stat: "REB", value: "214", lowerBetter: false },
                { stat_id: "16", stat: "AST", value: "136", lowerBetter: false },
                { stat_id: "17", stat: "ST", value: "38", lowerBetter: false },
                { stat_id: "18", stat: "BLK", value: "27", lowerBetter: false },
                { stat_id: "19", stat: "TO", value: "54", lowerBetter: true }
              ]
            },
            {
              team_key: "454.l.88214.t.7",
              name: "Splash Bros Dynasty",
              manager: "Alex",
              is_mine: false,
              rank: 4,
              record: "5-3",
              stats: [
                { stat_id: "5", stat: "FG%", value: ".471", lowerBetter: false },
                { stat_id: "8", stat: "FT%", value: ".841", lowerBetter: false },
                { stat_id: "10", stat: "3PTM", value: "64", lowerBetter: false },
                { stat_id: "12", stat: "PTS", value: "486", lowerBetter: false },
                { stat_id: "15", stat: "REB", value: "189", lowerBetter: false },
                { stat_id: "16", stat: "AST", value: "122", lowerBetter: false },
                { stat_id: "17", stat: "ST", value: "31", lowerBetter: false },
                { stat_id: "18", stat: "BLK", value: "29", lowerBetter: false },
                { stat_id: "19", stat: "TO", value: "61", lowerBetter: true }
              ]
            }
          ]
        },
        {
          week: 9,
          status: "midevent",
          teams: [
            {
              team_key: "454.l.88214.t.1",
              name: "Joker's Wild",
              manager: "Marc",
              rank: 1,
              record: "7-1",
              stats: [
                { stat_id: "5", stat: "FG%", value: ".512", lowerBetter: false },
                { stat_id: "12", stat: "PTS", value: "530", lowerBetter: false },
                { stat_id: "15", stat: "REB", value: "225", lowerBetter: false },
                { stat_id: "16", stat: "AST", value: "148", lowerBetter: false },
                { stat_id: "19", stat: "TO", value: "59", lowerBetter: true }
              ]
            },
            {
              team_key: "454.l.88214.t.5",
              name: "Dunkirk Ballers",
              manager: "Sam",
              rank: 5,
              record: "5-3",
              stats: [
                { stat_id: "5", stat: "FG%", value: ".462", lowerBetter: false },
                { stat_id: "12", stat: "PTS", value: "470", lowerBetter: false },
                { stat_id: "15", stat: "REB", value: "198", lowerBetter: false },
                { stat_id: "16", stat: "AST", value: "110", lowerBetter: false },
                { stat_id: "19", stat: "TO", value: "51", lowerBetter: true }
              ]
            }
          ]
        }
      ]
    },
    roster: {
      team_key: "454.l.88214.t.3",
      name: "Heat Checkers",
      date: today,
      players: [
        { player_key: "454.p.6022", name: "Shai Gilgeous-Alexander", nba_team: "OKC", selected_position: "PG", positions: ["PG"], display_position: "PG", status: "", percent_owned: 100 },
        { player_key: "454.p.6195", name: "Tyler Herro", nba_team: "MIA", selected_position: "SG", positions: ["PG", "SG"], display_position: "PG,SG", status: "", percent_owned: 96 },
        { player_key: "454.p.6391", name: "Derrick White", nba_team: "BOS", selected_position: "G", positions: ["PG", "SG"], display_position: "PG,SG", status: "", percent_owned: 94 },
        { player_key: "454.p.5831", name: "Jayson Tatum", nba_team: "BOS", selected_position: "SF", positions: ["SF", "PF"], display_position: "SF,PF", status: "", percent_owned: 100 },
        { player_key: "454.p.5185", name: "Giannis Antetokounmpo", nba_team: "MIA", selected_position: "PF", positions: ["PF", "C"], display_position: "PF,C", status: "", percent_owned: 100 },
        { player_key: "454.p.6548", name: "Jalen Williams", nba_team: "OKC", selected_position: "F", positions: ["SG", "SF", "PF"], display_position: "SG,SF,PF", status: "", percent_owned: 99 },
        { player_key: "454.p.5827", name: "Bam Adebayo", nba_team: "MIA", selected_position: "C", positions: ["PF", "C"], display_position: "PF,C", status: "", percent_owned: 98 },
        { player_key: "454.p.6661", name: "Victor Wembanyama", nba_team: "SAS", selected_position: "C", positions: ["C"], display_position: "C", status: "", percent_owned: 100 },
        { player_key: "454.p.6400", name: "Austin Reaves", nba_team: "LAL", selected_position: "Util", positions: ["PG", "SG"], display_position: "PG,SG", status: "GTD", injury_note: "Ankle", percent_owned: 91 },
        { player_key: "454.p.6552", name: "Trey Murphy III", nba_team: "NOP", selected_position: "BN", positions: ["SG", "SF", "PF"], display_position: "SG,SF,PF", status: "", percent_owned: 87 },
        { player_key: "454.p.6708", name: "Kel'el Ware", nba_team: "MIA", selected_position: "BN", positions: ["C"], display_position: "C", status: "", percent_owned: 64 },
        { player_key: "454.p.6177", name: "Ja Morant", nba_team: "MEM", selected_position: "IL", positions: ["PG"], display_position: "PG", status: "INJ", injury_note: "Shoulder", percent_owned: 95 }
      ]
    },
    standings: [
      { rank: 1, team_key: "454.l.88214.t.1", name: "Joker's Wild", manager: "Marc", is_mine: false, record: "7-1", gb: "-", streak: "W4", moves: 18, faab_balance: 74 },
      { rank: 2, team_key: "454.l.88214.t.3", name: "Heat Checkers", manager: "Yann", is_mine: true, record: "6-2", gb: "1", streak: "W3", moves: 22, faab_balance: 82 },
      { rank: 3, team_key: "454.l.88214.t.9", name: "Eurostep Express", manager: "Luka", is_mine: false, record: "6-2", gb: "1", streak: "W1", moves: 14, faab_balance: 65 },
      { rank: 4, team_key: "454.l.88214.t.7", name: "Splash Bros Dynasty", manager: "Alex", is_mine: false, record: "5-3", gb: "2", streak: "L1", moves: 19, faab_balance: 58 },
      { rank: 5, team_key: "454.l.88214.t.5", name: "Dunkirk Ballers", manager: "Sam", is_mine: false, record: "5-3", gb: "2", streak: "W2", moves: 11, faab_balance: 91 },
      { rank: 6, team_key: "454.l.88214.t.2", name: "Wemby Towers", manager: "Chloe", is_mine: false, record: "4-4", gb: "3", streak: "L2", moves: 16, faab_balance: 40 },
      { rank: 7, team_key: "454.l.88214.t.8", name: "Buzzer Beaters", manager: "Noah", is_mine: false, record: "4-4", gb: "3", streak: "W1", moves: 25, faab_balance: 33 },
      { rank: 8, team_key: "454.l.88214.t.11", name: "Corner Three Crew", manager: "Nina", is_mine: false, record: "3-5", gb: "4", streak: "L1", moves: 9, faab_balance: 88 }
    ],
    freeAgents: [
      { player_key: "454.p.6612", name: "Pelle Larsson", nba_team: "MIA", display_position: "SG,SF", positions: ["SG", "SF"], percent_owned: 42, status: "" },
      { player_key: "454.p.6510", name: "Tari Eason", nba_team: "HOU", display_position: "SF,PF", positions: ["SF", "PF"], percent_owned: 68, status: "" },
      { player_key: "454.p.6350", name: "Payton Pritchard", nba_team: "BOS", display_position: "PG,SG", positions: ["PG", "SG"], percent_owned: 71, status: "" },
      { player_key: "454.p.6580", name: "Bilal Coulibaly", nba_team: "WAS", display_position: "SG,SF", positions: ["SG", "SF"], percent_owned: 54, status: "" },
      { player_key: "454.p.6442", name: "Daniel Gafford", nba_team: "DAL", display_position: "C", positions: ["C"], percent_owned: 63, status: "GTD" }
    ],
    transactions: [
      {
        transaction_key: "454.l.88214.tr.42",
        type: "add/drop",
        status: "successful",
        timestamp: "Dec 18 · 19:22 UTC",
        players: [
          { name: "Kel'el Ware", nba_team: "MIA", type: "add", dest_team: "Heat Checkers", source_team: "freeagents" },
          { name: "Malik Beasley", nba_team: "DET", type: "drop", source_team: "Heat Checkers", dest_team: "waivers" }
        ]
      },
      {
        transaction_key: "454.l.88214.tr.41",
        type: "add",
        status: "successful",
        timestamp: "Dec 18 · 14:05 UTC",
        players: [
          { name: "Dyson Daniels", nba_team: "ATL", type: "add", dest_team: "Joker's Wild", source_team: "waivers" }
        ]
      }
    ]
  }
}
