# FantasyLens

Yahoo Fantasy Basketball cockpit for the [Omarchy](https://omarchy.org) top bar — live weekly head-to-head matchups with category-by-category bars, daily NBA lineup management with guarded slot moves, league standings, free agent search, transactions, and zero-terminal Yahoo OAuth setup.

![FantasyLens preview](preview.png)

## Features

- **Weekly Matchup (`Matchup` tab):** Hero head-to-head matchup card with live win/loss/tie score, category-by-category proportional bars (`FG%`, `FT%`, `3PTM`, `PTS`, `REB`, `AST`, `ST`, `BLK`, `TO` with lower-is-better turnover scoring) or H2H Points totals, week navigation (`◀ Week N ▶`), and every other league matchup below.
- **Daily Roster & Guarded Lineup Moves (`Roster` tab):** Calendar-day NBA lineup (`◀ Yesterday | Today | Tomorrow ▶`) sorted into starters, bench (`BN`), and injured list (`IL`/`IL+`) with injury badges (`GTD`, `INJ`, `O`) and `% Owned`. Click any slot pill to pick an eligible target slot and confirm with an action-bound 2-click banner — or enable `readOnlyMode` in settings for strictly view-only mode.
- **League Standings (`Standings` tab):** Full league table highlighting your team with playoff cutoff lines, records, GB, color-coded streaks, moves, and FAAB balances.
- **Free Agents & Transactions (`Waivers` tab):** Browse top available free agents and waivers filtered by position (`All`, `PG`, `SG`, `SF`, `PF`, `C`) or search by name, submit guarded Add/Drop/FAAB claims, and inspect recent league adds, drops, and trades.
- **Zero-Terminal Yahoo OAuth Setup:** Enter or paste your Yahoo Developer App Client ID & Secret directly inside the panel, authorize in your browser via Yahoo's out-of-band (`oob`) code flow, paste the verification code, and switch between multiple NBA leagues with one click. Shares `~/.config/yahoo-fantasy/` credentials seamlessly with `yahoo-fantasy-basketball`.
- **Compact Icon or Live Matchup Pill:** Toggle inline between a minimal fantasy trophy icon (green when winning, red when trailing) and a live weekly score pill (`W 6-3` / `L 3-6`).
- **7 built-in languages:** English, Danish, German, Spanish, French, Japanese, and Brazilian Portuguese.

## Security & Privacy

- **Fixed HTTPS origins:** Talks strictly to `https://api.login.yahoo.com` (OAuth token exchange/refresh) and `https://fantasysports.yahooapis.com` (Yahoo Fantasy Sports API v2) with system CA TLS verification, no redirects, 2 MiB response caps, and monotonic wall-clock deadlines.
- **Private `0600` credential & token storage:** Client credentials and OAuth tokens are passed exclusively over `stdin` (never CLI arguments), written atomically (`mkstemp` + `fchmod(0600)` + `fsync` + `os.replace`) into `~/.config/yahoo-fantasy/`, read with `O_NOFOLLOW | O_NONBLOCK` + UID checks, and never echoed in output or error messages.
- **Zero listening sockets (OOB OAuth 2.0):** Uses Yahoo's `oob` verification-code flow so no local HTTP server or open port is ever needed on your machine.
- **Guarded writes & read-only mode:** Lineup changes and add/drop claims require explicit 2-click confirmation bound to the exact player/date/slot, validate every Yahoo resource key against strict regexes, and can be disabled entirely via `readOnlyMode: true` or read-only `fspt-r` scope.
- **Safe QML text & web links:** All external strings use `PlainText`, tooltips pass through markup neutralization, and browser links are strictly allowlisted to official Yahoo domains.

## Installation & Removal

Install from the Omarchy Plugin Marketplace (or place the plugin directory in `~/.config/omarchy/plugins/io.github.yanntalhouarne.fantasy-lens`) and add it to your Omarchy bar:

```bash
omarchy plugin install io.github.yanntalhouarne.fantasy-lens
omarchy bar put io.github.yanntalhouarne.fantasy-lens --section right
```

To remove FantasyLens, uninstall via Omarchy and optionally remove `~/.config/yahoo-fantasy/` and `~/.cache/omarchy/fantasy-lens/`:

```bash
omarchy bar remove io.github.yanntalhouarne.fantasy-lens
omarchy plugin remove io.github.yanntalhouarne.fantasy-lens
```

## Dependencies

- **Python 3** (standard library only — zero third-party packages required)
- **`xdg-open`** (opens Yahoo OAuth authorization and Yahoo Fantasy web links)
- **`wl-paste`** (optional; powers the bounded `Paste` buttons in Setup)

## Configuration

| Setting | Default | Description |
| --- | --- | --- |
| `barDisplay` | `icon` | `icon` (compact fantasy trophy icon) or `pill` (live weekly matchup score). Toggleable in header. |
| `refreshIntervalSec` | `120` | Poll interval in seconds (`60`–`900`). |
| `readOnlyMode` | `false` | Disable in-panel lineup moves and add/drop controls. |

## License

MIT — see [LICENSE](LICENSE).
