import assert from "node:assert/strict"
import fs from "node:fs"
import vm from "node:vm"

const src = fs
  .readFileSync(new URL("../FantasyModel.js", import.meta.url), "utf8")
  .replace(/^\.pragma library\s*/m, "")

const ctx = {}
vm.runInNewContext(src, ctx)

// 1. Strict Yahoo URL allowlist
assert.equal(
  ctx.sanitizeWebUrl("https://basketball.fantasysports.yahoo.com/nba/88214"),
  "https://basketball.fantasysports.yahoo.com/nba/88214"
)
assert.equal(
  ctx.sanitizeWebUrl("https://api.login.yahoo.com/oauth2/request_auth?client_id=abc&state=123"),
  "https://api.login.yahoo.com/oauth2/request_auth?client_id=abc&state=123"
)
assert.equal(ctx.sanitizeWebUrl("http://basketball.fantasysports.yahoo.com/nba/1"), "")
assert.equal(ctx.sanitizeWebUrl("https://evil.example.com/phish"), "")
assert.equal(ctx.sanitizeWebUrl("https://user:pass@basketball.fantasysports.yahoo.com/"), "")
assert.equal(ctx.sanitizeWebUrl("https://api.login.yahoo.com/oauth2;rm -rf /"), "")
assert.equal(ctx.sanitizeLoopbackRedirect("https://127.0.0.1:8765/callback"), "https://127.0.0.1:8765/callback")
assert.equal(ctx.sanitizeLoopbackRedirect("http://127.0.0.1:8765/callback"), "https://127.0.0.1:8765/callback")
assert.equal(ctx.sanitizeLoopbackRedirect("https://evil.example/callback"), "https://127.0.0.1:8765/callback")

// 2. Markup neutralization
assert.equal(ctx.neutralizeMarkup("<img src=x> & <b>Heat</b>"), "&lt;img src=x&gt; &amp; &lt;b&gt;Heat&lt;/b&gt;")

// 3. Date shifting
assert.equal(ctx.shiftIsoDate("2026-12-19", 1), "2026-12-20")
assert.equal(ctx.shiftIsoDate("2026-12-19", -1), "2026-12-18")

// 4. H2H Categories matchup analysis (including lower-is-better TO)
const demo = ctx.buildDemoState()
const myM = ctx.findMyMatchup(demo.scoreboard, demo.myTeamKey)
assert.ok(myM)
const analysis = ctx.analyzeMatchup(myM, demo.league.scoring_type, demo.myTeamKey)
assert.equal(analysis.myTeam.name, "Heat Checkers")
assert.equal(analysis.oppTeam.name, "Splash Bros Dynasty")
assert.equal(analysis.myWins, 6) // FG%, PTS, REB, AST, ST, TO (54 < 61!)
assert.equal(analysis.oppWins, 3) // FT%, 3PTM, BLK
assert.equal(analysis.leadState, "winning")
assert.equal(analysis.pillScore, "6-3")

// 5. H2H Points matchup analysis
const ptsAnalysis = ctx.analyzeMatchup(
  {
    week: 4,
    status: "midevent",
    teams: [
      { team_key: "454.l.1.t.1", name: "Opp", points: 810.5, is_mine: false },
      { team_key: "454.l.1.t.2", name: "Mine", points: 842.0, is_mine: true }
    ]
  },
  "headpoint",
  "454.l.1.t.2"
)
assert.equal(ptsAnalysis.isPoints, true)
assert.equal(ptsAnalysis.leadState, "winning")
assert.equal(ptsAnalysis.pillScore, "842-811")

// 6. Roster sorting & eligible slot calculation
const sorted = ctx.sortRosterPlayers(demo.roster.players)
assert.equal(sorted[0].selected_position, "PG")
assert.equal(sorted[sorted.length - 1].selected_position, "IL")

const benchPlayer = demo.roster.players.find((p) => p.name === "Trey Murphy III")
const targets = ctx.eligibleTargetSlots(benchPlayer, demo.league.roster_positions)
assert.ok(targets.includes("SG") && targets.includes("SF") && targets.includes("PF") && targets.includes("F") && targets.includes("Util"))
assert.ok(!targets.includes("BN"))
assert.ok(!targets.includes("IL"))

const injuredPlayer = demo.roster.players.find((p) => p.name === "Ja Morant")
const injTargets = ctx.eligibleTargetSlots(injuredPlayer, demo.league.roster_positions)
assert.ok(injTargets.includes("PG") && injTargets.includes("G") && injTargets.includes("BN"))
assert.ok(!injTargets.includes("IL")) // already in IL

console.log("fantasy_model_test.mjs: ALL TESTS PASSED")
