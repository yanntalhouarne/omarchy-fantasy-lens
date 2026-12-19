#!/usr/bin/env python3
"""FantasyLens hardened Yahoo Fantasy Basketball helper.

Shares credential storage (~/.config/yahoo-fantasy/ or YAHOO_FANTASY_HOME) with
yahoo-fantasy-basketball while enforcing strict HTTPS origins, no redirects,
bounded response sizes, wall-clock deadlines, private 0600 atomic storage,
O_NOFOLLOW/UID checks, and stdin-only credential passing.
"""

from __future__ import annotations

import argparse
import base64
import datetime
import hmac
import json
import os
import re
import secrets
import ssl
import stat
import subprocess
import sys
import tempfile
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
import xml.etree.ElementTree as ET
from http.server import BaseHTTPRequestHandler, HTTPServer
from typing import Any

OAUTH_HOST = "api.login.yahoo.com"
API_HOST = "fantasysports.yahooapis.com"
AUTHORIZE_URL = f"https://{OAUTH_HOST}/oauth2/request_auth"
TOKEN_URL = f"https://{OAUTH_HOST}/oauth2/get_token"
API_BASE = f"https://{API_HOST}/fantasy/v2"
DEFAULT_REDIRECT = "http://127.0.0.1:8765/callback"
DEFAULT_SCOPE = "fspt-w"
USER_AGENT = "FantasyLens/1.0 (+https://github.com/yanntalhouarne/omarchy-fantasy-lens)"

MAX_RESPONSE_BYTES = 2 * 1024 * 1024
MAX_STDIN_BYTES = 16 * 1024
MAX_CONFIG_BYTES = 32 * 1024
MAX_PASTE_BYTES = 512
REQUEST_TIMEOUT_SEC = 10.0
WALL_DEADLINE_SEC = 16.0
SETTINGS_CACHE_TTL_SEC = 600

# Strict Yahoo Fantasy resource key & filter validators
LEAGUE_KEY_RE = re.compile(r"^(?:nba|\d+)\.l\.\d+$")
TEAM_KEY_RE = re.compile(r"^(?:nba|\d+)\.l\.\d+\.t\.\d+$")
PLAYER_KEY_RE = re.compile(r"^(?:nba|\d+)\.p\.\d+$")
TRANSACTION_KEY_RE = re.compile(r"^(?:nba|\d+)\.l\.\d+\.(?:tr\.\d+|pt\.\d+|w\.c\.[A-Za-z0-9_]+)$")
POSITION_RE = re.compile(r"^[A-Za-z][A-Za-z0-9+/]{0,7}$")
PLAYER_STATUSES = {"A", "FA", "W", "T", "K"}
PLAYER_SORTS = {"AR", "OR", "PTS", "NAME"}
SORT_TYPES = {"season", "date", "lastweek", "lastmonth"}
SCOPES = {"fspt-r", "fspt-w"}

_refresh_lock = threading.Lock()


class HelperError(RuntimeError):
    """User-facing helper error (never includes secrets)."""


def _trunc(val: Any, limit: int = 80) -> str:
    s = " ".join(str(val if val is not None else "").split())
    if len(s) > limit:
        return s[: limit - 1] + "…"
    return s


# ==================== KEY & INPUT VALIDATORS ====================


def validate_league_key(value: Any) -> str:
    s = str(value or "").strip()
    if not LEAGUE_KEY_RE.fullmatch(s):
        raise HelperError("Invalid Yahoo league key format")
    return s


def validate_team_key(value: Any) -> str:
    s = str(value or "").strip()
    if not TEAM_KEY_RE.fullmatch(s):
        raise HelperError("Invalid Yahoo team key format")
    return s


def validate_player_key(value: Any) -> str:
    s = str(value or "").strip()
    if not PLAYER_KEY_RE.fullmatch(s):
        raise HelperError("Invalid Yahoo player key format")
    return s


def validate_position(value: Any) -> str:
    s = str(value or "").strip()
    if not POSITION_RE.fullmatch(s):
        raise HelperError("Invalid roster slot")
    return s


def validate_iso_date(value: Any) -> str:
    s = str(value or "").strip()
    try:
        parsed = datetime.date.fromisoformat(s)
    except ValueError as exc:
        raise HelperError("Date must be YYYY-MM-DD") from exc
    if parsed.isoformat() != s:
        raise HelperError("Date must be YYYY-MM-DD")
    return s


def validate_week(value: Any) -> int:
    if isinstance(value, bool):
        raise HelperError("Week must be an integer")
    try:
        n = int(str(value).strip())
    except ValueError as exc:
        raise HelperError("Week must be an integer") from exc
    if not 1 <= n <= 30:
        raise HelperError("Week must be between 1 and 30")
    return n


def validate_scope(value: Any) -> str:
    s = str(value or DEFAULT_SCOPE).strip()
    if s not in SCOPES:
        raise HelperError("Scope must be fspt-r or fspt-w")
    return s


def validate_redirect(uri: Any) -> str:
    s = str(uri or DEFAULT_REDIRECT).strip() or DEFAULT_REDIRECT
    parsed = urllib.parse.urlparse(s)
    if parsed.scheme != "http" or parsed.hostname not in {"127.0.0.1", "localhost"}:
        raise HelperError("Redirect URI must be http://127.0.0.1:<port>/callback")
    if parsed.username or parsed.password:
        raise HelperError("Redirect URI cannot contain credentials")
    if parsed.path != "/callback" or parsed.params or parsed.query or parsed.fragment:
        raise HelperError("Redirect URI path must be /callback with no query")
    if not parsed.port or not (1024 <= parsed.port <= 65535):
        raise HelperError("Redirect URI must use an unprivileged port (1024–65535)")
    return s


def validate_search_text(value: Any) -> str:
    s = str(value or "").strip()
    if len(s) > 40:
        raise HelperError("Search query must be 40 characters or fewer")
    if any(ch in s for ch in "\r\n\t;/&?"):
        raise HelperError("Search query contains disallowed characters")
    return s


def validate_faab_bid(value: Any) -> int:
    if isinstance(value, bool):
        raise HelperError("FAAB bid must be an integer")
    try:
        n = int(str(value).strip())
    except ValueError as exc:
        raise HelperError("FAAB bid must be an integer") from exc
    if not 0 <= n <= 1000:
        raise HelperError("FAAB bid must be between 0 and 1000")
    return n


def _sanitize_yahoo_url(raw_url: Any) -> str:
    s = str(raw_url or "").strip()
    if not s or len(s) > 260 or any(c in s for c in "\r\n\t \"'<>`\\;|$"):
        return ""
    parsed = urllib.parse.urlparse(s)
    if parsed.scheme != "https" or parsed.username or parsed.password:
        return ""
    host = (parsed.hostname or "").lower()
    if host not in {"basketball.fantasysports.yahoo.com", "fantasysports.yahoo.com"}:
        return ""
    return s


# ==================== PRIVATE ATOMIC STORAGE ====================


def _config_home() -> str:
    override = os.environ.get("YAHOO_FANTASY_HOME")
    if override:
        return os.path.abspath(override)
    base = os.environ.get("XDG_CONFIG_HOME") or os.path.join(os.path.expanduser("~"), ".config")
    return os.path.join(base, "yahoo-fantasy")


def _cache_dir() -> str:
    override = os.environ.get("YAHOO_FANTASY_CACHE")
    if override:
        return os.path.abspath(override)
    base = os.environ.get("XDG_CACHE_HOME") or os.path.join(os.path.expanduser("~"), ".cache")
    return os.path.join(base, "omarchy", "fantasy-lens")


def _config_path() -> str:
    return os.path.join(_config_home(), "config.json")


def _token_path() -> str:
    return os.path.join(_config_home(), "tokens.json")


def _open_private_read(path: str, max_bytes: int, *, secret_file: bool = False) -> bytes | None:
    flags = os.O_RDONLY | getattr(os, "O_NOFOLLOW", 0) | getattr(os, "O_NONBLOCK", 0)
    try:
        fd = os.open(path, flags)
    except OSError:
        return None
    try:
        st = os.fstat(fd)
        if not stat.S_ISREG(st.st_mode):
            return None
        if st.st_uid != os.getuid():
            return None
        if secret_file and (st.st_mode & 0o077):
            try:
                os.fchmod(fd, 0o600)
            except OSError:
                return None
        if st.st_size > max_bytes:
            return None
        with os.fdopen(fd, "rb") as f:
            fd = -1
            return f.read(max_bytes + 1)[:max_bytes]
    finally:
        if fd >= 0:
            try:
                os.close(fd)
            except OSError:
                pass


def _write_private_atomic(path: str, data: bytes) -> None:
    parent = os.path.dirname(path)
    if os.path.islink(parent):
        raise HelperError("Refused symlinked configuration directory")
    os.makedirs(parent, mode=0o700, exist_ok=True)
    try:
        os.chmod(parent, 0o700)
    except OSError:
        pass
    fd, tmp_path = tempfile.mkstemp(prefix=".fl-", suffix=".tmp", dir=parent)
    try:
        os.fchmod(fd, 0o600)
        with os.fdopen(fd, "wb") as f:
            fd = -1
            f.write(data)
            f.flush()
            os.fsync(f.fileno())
        os.replace(tmp_path, path)
    except Exception:
        if fd >= 0:
            try:
                os.close(fd)
            except OSError:
                pass
        try:
            os.unlink(tmp_path)
        except OSError:
            pass
        raise


def load_config() -> dict[str, Any]:
    raw = _open_private_read(_config_path(), MAX_CONFIG_BYTES, secret_file=True)
    if not raw:
        return {}
    try:
        obj = json.loads(raw.decode("utf-8"))
        return obj if isinstance(obj, dict) else {}
    except Exception:
        return {}


def save_config(cfg: dict[str, Any]) -> None:
    _write_private_atomic(_config_path(), (json.dumps(cfg, indent=2) + "\n").encode("utf-8"))


def load_tokens() -> dict[str, Any]:
    raw = _open_private_read(_token_path(), MAX_CONFIG_BYTES, secret_file=True)
    if not raw:
        return {}
    try:
        obj = json.loads(raw.decode("utf-8"))
        return obj if isinstance(obj, dict) else {}
    except Exception:
        return {}


def save_tokens(tokens: dict[str, Any]) -> None:
    _write_private_atomic(_token_path(), (json.dumps(tokens, indent=2) + "\n").encode("utf-8"))


def clear_tokens() -> None:
    p = _token_path()
    try:
        st = os.lstat(p)
        if stat.S_ISREG(st.st_mode) and st.st_uid == os.getuid():
            os.unlink(p)
    except OSError:
        pass


# ==================== STRICT HTTPS TRANSPORT ====================


class _NoRedirectHandler(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        raise urllib.error.HTTPError(req.full_url, code, "Redirects refused", headers, fp)


def _https_request(
    url: str,
    allowed_host: str,
    *,
    method: str = "GET",
    body: bytes | None = None,
    headers: dict[str, str] | None = None,
    max_bytes: int = MAX_RESPONSE_BYTES,
    ssl_ctx: ssl.SSLContext | None = None,
) -> tuple[int, bytes]:
    parsed = urllib.parse.urlparse(url)
    if (
        parsed.scheme != "https"
        or parsed.username
        or parsed.password
        or (parsed.hostname or "").lower() != allowed_host.lower()
    ):
        raise HelperError("Refused request outside fixed HTTPS origin")

    ctx = ssl_ctx if ssl_ctx is not None else ssl.create_default_context()
    opener = urllib.request.build_opener(
        urllib.request.HTTPSHandler(context=ctx),
        _NoRedirectHandler(),
    )
    req_headers = {"User-Agent": USER_AGENT}
    if headers:
        req_headers.update(headers)
    req = urllib.request.Request(url, data=body, headers=req_headers, method=method)

    deadline = time.monotonic() + WALL_DEADLINE_SEC
    buf = bytearray()
    with opener.open(req, timeout=REQUEST_TIMEOUT_SEC) as resp:
        code = int(resp.status)
        while True:
            if time.monotonic() > deadline:
                raise HelperError("Yahoo request timed out")
            remaining = max_bytes - len(buf)
            if remaining <= 0:
                raise HelperError("Yahoo response exceeded size limit")
            chunk = resp.read1(min(65536, remaining + 1)) if hasattr(resp, "read1") else resp.read(min(65536, remaining + 1))
            if not chunk:
                break
            buf.extend(chunk)
            if len(buf) > max_bytes:
                raise HelperError("Yahoo response exceeded size limit")
        return code, bytes(buf)


# ==================== YAHOO OAUTH 2.0 ====================


def build_authorize_url(client_id: str, redirect_uri: str, scope: str, state: str) -> str:
    query = urllib.parse.urlencode({
        "client_id": client_id,
        "redirect_uri": redirect_uri,
        "response_type": "code",
        "scope": scope,
        "state": state,
    })
    return f"{AUTHORIZE_URL}?{query}"


def _token_request(
    cfg: dict[str, Any],
    form: dict[str, str],
    *,
    token_url: str = TOKEN_URL,
    allow_test_host: str | None = None,
    ssl_ctx: ssl.SSLContext | None = None,
) -> dict[str, Any]:
    body = urllib.parse.urlencode(form).encode("utf-8")
    basic = base64.b64encode(f"{cfg['client_id']}:{cfg['client_secret']}".encode("utf-8")).decode("ascii")
    try:
        _, raw = _https_request(
            token_url,
            allow_test_host or OAUTH_HOST,
            method="POST",
            body=body,
            headers={
                "Authorization": f"Basic {basic}",
                "Content-Type": "application/x-www-form-urlencoded",
            },
            ssl_ctx=ssl_ctx,
        )
        payload = json.loads(raw.decode("utf-8"))
    except urllib.error.HTTPError as exc:
        raise HelperError(f"Yahoo login token request failed (HTTP {exc.code})") from exc
    except (urllib.error.URLError, TimeoutError, json.JSONDecodeError) as exc:
        raise HelperError("Could not reach Yahoo OAuth service") from exc

    if not isinstance(payload, dict) or not payload.get("access_token"):
        raise HelperError("Yahoo did not return an access token")
    expires_in = int(payload.get("expires_in") or 3600)
    return {
        "access_token": str(payload["access_token"]),
        "refresh_token": payload.get("refresh_token"),
        "expires_at": int(time.time()) + expires_in,
        "token_type": str(payload.get("token_type") or "bearer"),
    }


def _token_expired(tokens: dict[str, Any]) -> bool:
    try:
        return int(tokens.get("expires_at") or 0) - 60 <= int(time.time())
    except (TypeError, ValueError):
        return True


def _require_app() -> dict[str, Any]:
    cfg = load_config()
    if not cfg.get("client_id") or not cfg.get("client_secret"):
        raise HelperError("Yahoo app Client ID and Secret are not configured yet")
    cfg.setdefault("redirect_uri", DEFAULT_REDIRECT)
    cfg.setdefault("scope", DEFAULT_SCOPE)
    return cfg


def get_access_token(
    *,
    force_refresh: bool = False,
    token_url: str = TOKEN_URL,
    allow_test_host: str | None = None,
    ssl_ctx: ssl.SSLContext | None = None,
) -> str:
    with _refresh_lock:
        tokens = load_tokens()
        if not tokens.get("refresh_token"):
            raise HelperError("Not signed in to Yahoo yet")
        if force_refresh or _token_expired(tokens):
            cfg = _require_app()
            refreshed = _token_request(
                cfg,
                {"grant_type": "refresh_token", "refresh_token": str(tokens["refresh_token"])},
                token_url=token_url,
                allow_test_host=allow_test_host,
                ssl_ctx=ssl_ctx,
            )
            if not refreshed.get("refresh_token"):
                refreshed["refresh_token"] = tokens["refresh_token"]
            save_tokens(refreshed)
            tokens = refreshed
        tok = tokens.get("access_token")
        if not isinstance(tok, str) or not tok:
            raise HelperError("Yahoo session expired; please sign in again")
        return tok


def auth_status() -> dict[str, Any]:
    cfg = load_config()
    tokens = load_tokens()
    configured = bool(cfg.get("client_id") and cfg.get("client_secret"))
    logged_in = bool(tokens.get("access_token") and tokens.get("refresh_token"))
    return {
        "ok": True,
        "configured": configured,
        "loggedIn": logged_in,
        "scope": str(cfg.get("scope") or DEFAULT_SCOPE),
        "redirectUri": str(cfg.get("redirect_uri") or DEFAULT_REDIRECT),
        "leagueKey": str(cfg.get("league_key") or ""),
        "canWrite": str(cfg.get("scope") or DEFAULT_SCOPE) == "fspt-w",
        "clientIdHint": _trunc(cfg.get("client_id") or "", 14) if configured else "",
    }


def save_app(client_id: str, client_secret: str, redirect_uri: str = DEFAULT_REDIRECT, scope: str = DEFAULT_SCOPE) -> dict[str, Any]:
    cid = str(client_id or "").strip()
    csec = str(client_secret or "").strip()
    if not cid or not csec:
        raise HelperError("Both Client ID and Client Secret are required")
    if len(cid) > 256 or len(csec) > 256:
        raise HelperError("Credentials exceed maximum length")
    redir = validate_redirect(redirect_uri)
    sc = validate_scope(scope)
    cfg = load_config()
    cfg.update({
        "client_id": cid,
        "client_secret": csec,
        "redirect_uri": redir,
        "scope": sc,
    })
    save_config(cfg)
    return auth_status()


class _CallbackServer(HTTPServer):
    allow_reuse_address = True
    query: dict[str, str] | None = None


class _CallbackHandler(BaseHTTPRequestHandler):
    server: _CallbackServer

    def do_GET(self) -> None:  # noqa: N802
        parsed = urllib.parse.urlparse(self.path)
        if parsed.path != "/callback":
            self.send_error(404)
            return
        vals = urllib.parse.parse_qs(parsed.query)
        self.server.query = {k: v[0] for k, v in vals.items() if v}
        body = (
            b"<!doctype html><html><body style='font-family:sans-serif;background:#0f131a;color:#e8edf6;padding:32px;'>"
            b"<h2>FantasyLens connected to Yahoo Fantasy</h2>"
            b"<p>You can close this tab and return to your Omarchy bar.</p></body></html>"
        )
        self.send_response(200)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, fmt: str, *args: Any) -> None:
        return


def run_oauth_login(timeout_seconds: int = 180) -> dict[str, Any]:
    timeout_seconds = max(30, min(300, int(timeout_seconds)))
    cfg = _require_app()
    redirect = validate_redirect(cfg["redirect_uri"])
    state = secrets.token_urlsafe(24)
    url = build_authorize_url(str(cfg["client_id"]), redirect, str(cfg["scope"]), state)
    port = urllib.parse.urlparse(redirect).port or 8765

    try:
        # Strictly bind to loopback 127.0.0.1 only.
        srv = _CallbackServer(("127.0.0.1", port), _CallbackHandler)
    except OSError as exc:
        raise HelperError(f"Could not bind local callback on 127.0.0.1:{port} ({exc.strerror or exc})") from exc

    srv.timeout = 1.0
    # Emit authorize_url immediately so BarWidget.qml opens it in the user's browser.
    print(json.dumps({"event": "authorize_url", "url": url}), flush=True)

    deadline = time.monotonic() + timeout_seconds
    try:
        while time.monotonic() < deadline and srv.query is None:
            srv.handle_request()
    finally:
        srv.server_close()

    if srv.query is None:
        raise HelperError("Timed out waiting for Yahoo login callback")
    if srv.query.get("error"):
        desc = _trunc(srv.query.get("error_description") or srv.query.get("error"), 100)
        raise HelperError(f"Yahoo authorization declined: {desc}")
    got_state = str(srv.query.get("state") or "")
    code = str(srv.query.get("code") or "")
    if not code or not hmac.compare_digest(got_state, state):
        raise HelperError("Yahoo login state mismatch; please try signing in again")

    tokens = _token_request(
        cfg,
        {
            "grant_type": "authorization_code",
            "redirect_uri": redirect,
            "code": code,
        },
    )
    save_tokens(tokens)
    out = auth_status()
    out["event"] = "done"
    return out


# ==================== YAHOO JSON FLATTENING & PARSERS ====================


def _collection_indexes(node: dict[str, Any]) -> list[int] | None:
    if "count" not in node:
        return None
    idxs: list[int] = []
    for k in node:
        if k == "count":
            continue
        if isinstance(k, str) and k.isdigit():
            idxs.append(int(k))
        else:
            return None
    return sorted(idxs)


def _disjoint(values: list[dict[str, Any]]) -> bool:
    seen: set[str] = set()
    for val in values:
        ks = set(val)
        if seen & ks:
            return False
        seen.update(ks)
    return True


def flatten(node: Any) -> Any:
    if isinstance(node, list):
        vals = [flatten(x) for x in node]
        if vals and all(isinstance(v, dict) for v in vals) and _disjoint(vals):
            merged: dict[str, Any] = {}
            for v in vals:
                merged.update(v)
            return merged
        return vals
    if isinstance(node, dict):
        idxs = _collection_indexes(node)
        if idxs is not None:
            return [flatten(node[str(i)]) for i in idxs]
        return {k: flatten(v) for k, v in node.items()}
    return node


def content(payload: Any) -> Any:
    if isinstance(payload, dict) and "fantasy_content" in payload:
        return flatten(payload["fantasy_content"])
    return flatten(payload)


def _nodes(node: Any) -> list[dict[str, Any]]:
    wrappers = ("league", "team", "player", "game", "user", "matchup", "transaction", "game_week")
    if isinstance(node, dict):
        for w in ("league", "team", "player", "game", "user"):
            if len(node) == 1 and isinstance(node.get(w), dict):
                return [node[w]]
        return [node]
    if isinstance(node, list):
        rows: list[dict[str, Any]] = []
        for item in node:
            if not isinstance(item, dict):
                continue
            unwrapped = None
            if len(item) == 1:
                for w in wrappers:
                    if isinstance(item.get(w), dict):
                        unwrapped = item[w]
                        break
            rows.append(unwrapped if unwrapped is not None else item)
        return rows
    return []


def _num(val: Any) -> int | None:
    if isinstance(val, bool) or val in (None, ""):
        return None
    try:
        return int(val)
    except (TypeError, ValueError):
        return None


def _dec(val: Any) -> float | int | None:
    if isinstance(val, bool) or val in (None, "", "-"):
        return None
    try:
        n = float(val)
    except (TypeError, ValueError):
        return None
    return int(n) if n.is_integer() else round(n, 3)


def _flag(val: Any) -> bool:
    return str(val).lower() in {"1", "true", "yes"}


def _league_node(payload: Any) -> dict[str, Any]:
    data = content(payload)
    lg = data.get("league", data) if isinstance(data, dict) else {}
    if isinstance(lg, list):
        lg = flatten(lg)
    return lg if isinstance(lg, dict) else {}


def _managers(node: Any) -> list[dict[str, Any]]:
    if isinstance(node, dict) and any(k in node for k in ("nickname", "manager_id", "guid")):
        return [node]
    if isinstance(node, dict) and "manager" in node:
        return _managers(node["manager"])
    if isinstance(node, list):
        out: list[dict[str, Any]] = []
        for x in node:
            out.extend(_managers(x))
        return out
    return []


def _positions(node: Any) -> list[str]:
    found: list[str] = []

    def walk(v: Any) -> None:
        if isinstance(v, str):
            found.append(v)
        elif isinstance(v, list):
            for x in v:
                walk(x)
        elif isinstance(v, dict):
            if "position" in v:
                walk(v["position"])
            elif "roster_position" in v:
                walk(v["roster_position"])

    walk(node)
    uniq: list[str] = []
    for p in found:
        if p and p not in uniq:
            uniq.append(p)
    return uniq


def _stats(node: Any, stat_meta: dict[str, dict[str, Any]] | None) -> list[dict[str, Any]]:
    if not isinstance(node, dict):
        return []
    src = node.get("stats", node)
    rows: list[dict[str, Any]] = []
    for item in _nodes(src):
        st = item.get("stat", item) if isinstance(item, dict) else {}
        if not isinstance(st, dict) or st.get("stat_id") is None:
            continue
        sid = str(st.get("stat_id"))
        val = st.get("value")
        if val in (None, "", "-"):
            continue
        meta = (stat_meta or {}).get(sid, {})
        label = str(meta.get("label") or sid)
        lower_better = bool(meta.get("lowerBetter")) or label.upper() in {"TO", "TURNOVERS"}
        rows.append({
            "stat_id": sid,
            "stat": _trunc(label, 14),
            "value": _trunc(val, 14),
            "lowerBetter": lower_better,
        })
    return rows


def _team(node: Any, stat_meta: dict[str, dict[str, Any]] | None = None) -> dict[str, Any]:
    t = flatten(node) if (not isinstance(node, dict) or "team_key" not in node) else node
    if isinstance(t, dict) and isinstance(t.get("team"), dict):
        t = t["team"]
    if not isinstance(t, dict):
        t = {}
    standings = t.get("team_standings") if isinstance(t.get("team_standings"), dict) else {}
    totals = standings.get("outcome_totals") if isinstance(standings.get("outcome_totals"), dict) else {}
    pts_obj = t.get("team_points") or standings.get("points_for")
    pts_total = pts_obj.get("total") if isinstance(pts_obj, dict) else pts_obj
    mgrs = _managers(t.get("managers"))

    rec = ""
    if totals:
        w = totals.get("wins", "0")
        l = totals.get("losses", "0")
        ties = totals.get("ties", "0")
        rec = f"{w}-{l}" + (f"-{ties}" if str(ties) not in {"0", ""} else "")

    st_obj = standings.get("streak") if isinstance(standings.get("streak"), dict) else {}
    streak = ""
    if st_obj.get("value") not in (None, "", "0"):
        pref = {"win": "W", "loss": "L", "tie": "T"}.get(str(st_obj.get("type") or ""), "")
        streak = f"{pref}{st_obj.get('value')}"

    out: dict[str, Any] = {
        "team_key": str(t.get("team_key") or ""),
        "name": _trunc(t.get("name") or "", 32),
        "manager": _trunc(mgrs[0].get("nickname") or "", 22) if mgrs else "",
        "is_mine": any(_flag(m.get("is_current_login")) for m in mgrs),
        "rank": _num(standings.get("rank")) or 0,
        "record": rec,
        "gb": _trunc(standings.get("games_back") or "-", 8),
        "points_for": _dec(standings.get("points_for")),
        "points_against": _dec(standings.get("points_against")),
        "points": _dec(pts_total),
        "streak": streak,
        "moves": _num(t.get("number_of_moves")) or 0,
        "trades": _num(t.get("number_of_trades")) or 0,
        "faab_balance": _num(t.get("faab_balance") or standings.get("faab_balance")),
    }
    if stat_meta is not None:
        out["stats"] = _stats(t.get("team_stats"), stat_meta)
    return out


def _player(node: Any, stat_meta: dict[str, dict[str, Any]] | None = None) -> dict[str, Any]:
    p = node.get("player", node) if isinstance(node, dict) else {}
    if not isinstance(p, dict):
        p = {}
    name_obj = p.get("name")
    full_name = name_obj.get("full") if isinstance(name_obj, dict) else name_obj
    ownership = p.get("ownership") if isinstance(p.get("ownership"), dict) else {}
    pct = p.get("percent_owned")
    if isinstance(pct, dict):
        pct = pct.get("value")
    sel = p.get("selected_position")
    if isinstance(sel, list):
        sel = sel[0] if sel else {}
    if not isinstance(sel, dict):
        sel = {}
    pts_obj = p.get("player_points")
    pts_val = pts_obj.get("total") if isinstance(pts_obj, dict) else pts_obj

    out: dict[str, Any] = {
        "player_key": str(p.get("player_key") or ""),
        "name": _trunc(full_name or "", 30),
        "nba_team": _trunc(p.get("editorial_team_abbr") or "", 6).upper(),
        "positions": _positions(p.get("eligible_positions") or p.get("display_position"))[:8],
        "display_position": _trunc(p.get("display_position") or "", 16),
        "status": _trunc(p.get("status") or "", 8),
        "injury_note": _trunc(p.get("injury_note") or p.get("status_full") or "", 40),
        "selected_position": _trunc(sel.get("position") or "", 8),
        "points": _dec(pts_val),
        "percent_owned": _num(pct),
        "owner": _trunc(ownership.get("owner_team_name") or ownership.get("ownership_type") or "", 28),
    }
    if stat_meta is not None:
        out["stats"] = _stats(p.get("player_stats"), stat_meta)
    return out


def parse_leagues(payload: Any) -> list[dict[str, Any]]:
    data = content(payload)
    out: list[dict[str, Any]] = []
    for user in _nodes(data.get("users", data.get("user"))):
        for game in _nodes(user.get("games", user.get("game"))):
            season = str(game.get("season") or "")
            for lg in _nodes(game.get("leagues", game.get("league"))):
                if "league_key" not in lg or "team_key" in lg:
                    continue
                out.append({
                    "league_key": str(lg.get("league_key") or ""),
                    "name": _trunc(lg.get("name") or "", 42),
                    "season": str(lg.get("season") or season),
                    "num_teams": _num(lg.get("num_teams")) or 0,
                    "scoring_type": _trunc(lg.get("scoring_type") or "head", 20),
                    "current_week": _num(lg.get("current_week")) or 1,
                    "url": _sanitize_yahoo_url(lg.get("url")),
                })
    return out


def parse_settings(payload: Any) -> dict[str, Any]:
    lg = _league_node(payload)
    st_blk = lg.get("settings")
    if isinstance(st_blk, list):
        st_blk = st_blk[0] if st_blk and isinstance(st_blk[0], dict) else {}
    if not isinstance(st_blk, dict):
        st_blk = {}

    rp_src = st_blk.get("roster_positions") if "roster_positions" in st_blk else lg.get("roster_positions")
    positions: list[dict[str, Any]] = []
    for item in _nodes(rp_src):
        slot = item.get("roster_position", item)
        if isinstance(slot, dict) and slot.get("position"):
            positions.append({
                "position": _trunc(slot.get("position"), 8),
                "count": _num(slot.get("count")) or 1,
            })

    stats: list[dict[str, Any]] = []
    raw_cats = st_blk.get("stat_categories") if "stat_categories" in st_blk else lg.get("stat_categories")
    cats = raw_cats if isinstance(raw_cats, dict) else {}
    for item in _nodes(cats.get("stats")):
        st = item.get("stat", item)
        if isinstance(st, dict) and st.get("stat_id") is not None:
            if str(st.get("enabled", "1")) != "1":
                continue
            disp = _trunc(st.get("display_name") or st.get("name") or st.get("stat_id"), 14)
            is_display_only = _flag(st.get("is_only_display_stat"))
            sort_order = str(st.get("sort_order", "1"))
            stats.append({
                "stat_id": str(st.get("stat_id")),
                "name": _trunc(st.get("name") or disp, 28),
                "display_name": disp,
                "lowerBetter": sort_order == "0" or disp.upper() in {"TO", "TURNOVERS"},
                "displayOnly": is_display_only,
            })

    return {
        "league_key": str(lg.get("league_key") or ""),
        "name": _trunc(lg.get("name") or "", 42),
        "season": str(lg.get("season") or ""),
        "scoring_type": _trunc(lg.get("scoring_type") or "head", 20),
        "num_teams": _num(lg.get("num_teams")) or 0,
        "current_week": _num(lg.get("current_week")) or 1,
        "start_week": _num(lg.get("start_week")) or 1,
        "end_week": _num(lg.get("end_week")) or 24,
        "uses_faab": _flag(st_blk.get("uses_faab") if "uses_faab" in st_blk else lg.get("uses_faab")),
        "roster_positions": positions,
        "stat_categories": stats,
        "url": _sanitize_yahoo_url(lg.get("url")),
    }


def _stat_meta_map(settings: dict[str, Any]) -> dict[str, dict[str, Any]]:
    out: dict[str, dict[str, Any]] = {}
    for st in settings.get("stat_categories") or []:
        sid = str(st.get("stat_id") or "")
        if sid:
            out[sid] = {
                "label": st.get("display_name") or st.get("name") or sid,
                "lowerBetter": bool(st.get("lowerBetter")),
                "displayOnly": bool(st.get("displayOnly")),
            }
    return out


def parse_standings(payload: Any) -> list[dict[str, Any]]:
    lg = _league_node(payload)
    st = lg.get("standings") or {}
    if isinstance(st, list):
        st = st[0] if st else {}
    teams: list[dict[str, Any]] = []
    if isinstance(st, dict):
        for t in _nodes(st.get("teams")):
            teams.append(_team(t))
    teams.sort(key=lambda x: (x.get("rank") or 999, x.get("name") or ""))
    return teams


def parse_scoreboard(payload: Any, stat_meta: dict[str, dict[str, Any]]) -> dict[str, Any]:
    lg = _league_node(payload)
    sb = lg.get("scoreboard") or {}
    if isinstance(sb, list):
        sb = sb[0] if sb else {}
    week = _num(sb.get("week")) if isinstance(sb, dict) else None
    matchups: list[dict[str, Any]] = []
    src = sb.get("matchups") if isinstance(sb, dict) else None
    for item in _nodes(src):
        m = item.get("matchup", item) if isinstance(item, dict) else {}
        if not isinstance(m, dict):
            continue
        m_teams = [_team(t, stat_meta) for t in _nodes(m.get("teams"))]
        # Filter out display-only stats (like FGM/A) from head-to-head scoring comparison
        for mt in m_teams:
            mt["stats"] = [s for s in (mt.get("stats") or []) if not (stat_meta.get(s["stat_id"], {}).get("displayOnly"))]
        matchups.append({
            "week": _num(m.get("week")) or week or 1,
            "status": _trunc(m.get("status") or "midevent", 16),
            "winner_team_key": str(m.get("winner_team_key") or ""),
            "is_tied": _flag(m.get("is_tied")),
            "teams": m_teams[:2],
        })
    return {"week": week or 1, "matchups": matchups}


def parse_roster(payload: Any, stat_meta: dict[str, dict[str, Any]] | None = None) -> dict[str, Any]:
    data = content(payload)
    t: dict[str, Any] = {}
    if isinstance(data, dict):
        if isinstance(data.get("team"), dict) and "team_key" in data["team"]:
            t = data["team"]
        elif isinstance(data.get("league"), dict) and isinstance(data["league"].get("teams"), list) and data["league"]["teams"]:
            first = data["league"]["teams"][0]
            t = first.get("team", first) if isinstance(first, dict) else {}
        elif "team_key" in data:
            t = data
    r = t.get("roster") or {}
    if isinstance(r, list):
        r = r[0] if r else {}
    players = [_player(p, stat_meta) for p in _nodes(r.get("players"))] if isinstance(r, dict) else []
    return {
        "team_key": str(t.get("team_key") or ""),
        "name": _trunc(t.get("name") or "", 32),
        "date": str(r.get("date") or "") if isinstance(r, dict) else "",
        "week": _num(r.get("week")) if isinstance(r, dict) else None,
        "players": players,
    }


def parse_players(payload: Any, stat_meta: dict[str, dict[str, Any]] | None = None) -> list[dict[str, Any]]:
    data = content(payload)
    lg = data.get("league", data) if isinstance(data, dict) else {}
    if isinstance(lg, dict) and "players" in lg:
        src = lg.get("players")
    elif isinstance(data, dict) and "players" in data:
        src = data.get("players")
    else:
        src = data.get("player") if isinstance(data, dict) else None
    return [_player(p, stat_meta) for p in _nodes(src)]


def parse_transactions(payload: Any) -> list[dict[str, Any]]:
    data = content(payload)
    lg = data.get("league", data) if isinstance(data, dict) else {}
    src = lg.get("transactions") if isinstance(lg, dict) else None
    if src is None and isinstance(data, dict):
        src = data.get("transactions", data.get("transaction"))
    rows: list[dict[str, Any]] = []
    for item in _nodes(src):
        tx = item.get("transaction", item) if isinstance(item, dict) else {}
        if not isinstance(tx, dict) or "transaction_key" not in tx:
            continue
        ts_val = tx.get("timestamp")
        ts_str = ""
        try:
            if ts_val not in (None, ""):
                ts_str = datetime.datetime.fromtimestamp(int(ts_val), datetime.timezone.utc).strftime("%b %d · %H:%M UTC")
        except (TypeError, ValueError, OSError):
            ts_str = _trunc(ts_val, 20)
        players_out: list[dict[str, str]] = []
        for pnode in _nodes(tx.get("players")):
            pl = _player(pnode)
            p_raw = pnode.get("player", pnode) if isinstance(pnode, dict) else {}
            tdata = p_raw.get("transaction_data") if isinstance(p_raw, dict) else {}
            if isinstance(tdata, list):
                tdata = tdata[0] if tdata else {}
            if not isinstance(tdata, dict):
                tdata = {}
            players_out.append({
                "player_key": pl["player_key"],
                "name": pl["name"],
                "nba_team": pl["nba_team"],
                "type": _trunc(tdata.get("type") or "", 14),
                "source_team": _trunc(tdata.get("source_team_name") or tdata.get("source_type") or "", 26),
                "dest_team": _trunc(tdata.get("destination_team_name") or tdata.get("destination_type") or "", 26),
            })
        rows.append({
            "transaction_key": str(tx.get("transaction_key") or ""),
            "type": _trunc(tx.get("type") or "", 16),
            "status": _trunc(tx.get("status") or "", 16),
            "timestamp": ts_str,
            "players": players_out[:6],
        })
    return rows[:20]


# ==================== XML WRITE BUILDERS ====================


def build_lineup_xml(date_str: str, moves: list[dict[str, Any]]) -> str:
    cov = validate_iso_date(date_str)
    if not isinstance(moves, list) or not moves or len(moves) > 20:
        raise HelperError("Lineup moves must include 1 to 20 player moves")
    root = ET.Element("fantasy_content")
    roster = ET.SubElement(root, "roster")
    ET.SubElement(roster, "coverage_type").text = "date"
    ET.SubElement(roster, "date").text = cov
    players = ET.SubElement(roster, "players")
    for mv in moves:
        if not isinstance(mv, dict):
            raise HelperError("Each move must specify player_key and position")
        p = ET.SubElement(players, "player")
        ET.SubElement(p, "player_key").text = validate_player_key(mv.get("player_key"))
        ET.SubElement(p, "position").text = validate_position(mv.get("position"))
    return '<?xml version="1.0"?>' + ET.tostring(root, encoding="unicode")


def build_add_drop_xml(
    team_key: str,
    add_player: str | None = None,
    drop_player: str | None = None,
    faab_bid: Any = None,
) -> str:
    tkey = validate_team_key(team_key)
    ak = validate_player_key(add_player) if add_player else None
    dk = validate_player_key(drop_player) if drop_player else None
    if not ak and not dk:
        raise HelperError("Select a player to add, drop, or both")
    bid = validate_faab_bid(faab_bid) if (faab_bid is not None and str(faab_bid).strip() != "") else None
    if bid is not None and not ak:
        raise HelperError("FAAB bid only applies when adding a player")

    kind = "add/drop" if (ak and dk) else ("add" if ak else "drop")
    root = ET.Element("fantasy_content")
    tx = ET.SubElement(root, "transaction")
    ET.SubElement(tx, "type").text = kind
    parent = ET.SubElement(tx, "players") if (ak and dk) else tx
    if ak:
        p = ET.SubElement(parent, "player")
        ET.SubElement(p, "player_key").text = ak
        td = ET.SubElement(p, "transaction_data")
        ET.SubElement(td, "type").text = "add"
        ET.SubElement(td, "destination_team_key").text = tkey
        if bid is not None:
            ET.SubElement(td, "faab_bid").text = str(bid)
    if dk:
        p = ET.SubElement(parent, "player")
        ET.SubElement(p, "player_key").text = dk
        td = ET.SubElement(p, "transaction_data")
        ET.SubElement(td, "type").text = "drop"
        ET.SubElement(td, "source_team_key").text = tkey
    return '<?xml version="1.0"?>' + ET.tostring(root, encoding="unicode")


# ==================== YAHOO FANTASY CLIENT ====================


class FantasyClient:
    def __init__(
        self,
        *,
        api_base: str = API_BASE,
        token_url: str = TOKEN_URL,
        allow_test_host: str | None = None,
        ssl_ctx: ssl.SSLContext | None = None,
    ) -> None:
        self.api_base = api_base.rstrip("/")
        self.token_url = token_url
        self.allow_test_host = allow_test_host
        self.ssl_ctx = ssl_ctx

    def _send(self, method: str, path: str, body: str | None = None, retry: bool = True) -> Any:
        sep = "&" if "?" in path else "?"
        url = f"{self.api_base}/{path}{sep}format=json"
        tok = get_access_token(
            token_url=self.token_url,
            allow_test_host=self.allow_test_host,
            ssl_ctx=self.ssl_ctx,
        )
        headers = {
            "Authorization": f"Bearer {tok}",
            "Accept": "application/json",
        }
        data = body.encode("utf-8") if body is not None else None
        if data is not None:
            headers["Content-Type"] = "application/xml"
        try:
            _, raw = _https_request(
                url,
                self.allow_test_host or API_HOST,
                method=method,
                body=data,
                headers=headers,
                ssl_ctx=self.ssl_ctx,
            )
        except urllib.error.HTTPError as exc:
            err_raw = exc.read(4096)
            if exc.code == 401 and retry:
                get_access_token(
                    force_refresh=True,
                    token_url=self.token_url,
                    allow_test_host=self.allow_test_host,
                    ssl_ctx=self.ssl_ctx,
                )
                return self._send(method, path, body, retry=False)
            raise HelperError(self._extract_error(exc.code, err_raw)) from exc
        except (urllib.error.URLError, TimeoutError) as exc:
            raise HelperError("Could not reach Yahoo Fantasy API") from exc

        text = raw.decode("utf-8", errors="replace").strip()
        if not text:
            return {"ok": True}
        try:
            return json.loads(text)
        except json.JSONDecodeError:
            return {"ok": True}

    @staticmethod
    def _extract_error(code: int, raw: bytes) -> str:
        txt = raw.decode("utf-8", errors="replace")
        try:
            obj = json.loads(txt)
            if isinstance(obj, dict):
                err = obj.get("error")
                if isinstance(err, dict) and err.get("description"):
                    return _trunc(f"Yahoo HTTP {code}: {err['description']}", 140)
                if isinstance(err, str):
                    return _trunc(f"Yahoo HTTP {code}: {err}", 140)
        except Exception:
            pass
        s = txt.find("<description>")
        e = txt.find("</description>")
        if s != -1 and e > s:
            return _trunc(f"Yahoo HTTP {code}: {txt[s + 13 : e]}", 140)
        return f"Yahoo Fantasy returned HTTP {code}"

    def list_leagues(self) -> list[dict[str, Any]]:
        return parse_leagues(self._send("GET", "users;use_login=1/games;game_keys=nba/leagues"))

    def select_league(self, league_key: str) -> dict[str, Any]:
        lk = validate_league_key(league_key)
        self._send("GET", f"league/{lk}")
        cfg = load_config()
        cfg["league_key"] = lk
        save_config(cfg)
        return {"ok": True, "leagueKey": lk}

    def get_settings(self, league_key: str, *, force: bool = False) -> dict[str, Any]:
        lk = validate_league_key(league_key)
        safe_name = lk.replace(".", "_")
        cache_path = os.path.join(_cache_dir(), f"settings_{safe_name}.json")
        if not force:
            try:
                st = os.lstat(cache_path)
                if (
                    stat.S_ISREG(st.st_mode)
                    and st.st_uid == os.getuid()
                    and (time.time() - st.st_mtime) < SETTINGS_CACHE_TTL_SEC
                ):
                    raw = _open_private_read(cache_path, MAX_RESPONSE_BYTES)
                    if raw:
                        obj = json.loads(raw.decode("utf-8"))
                        if isinstance(obj, dict) and obj.get("league_key") == lk:
                            return obj
            except Exception:
                pass
        parsed = parse_settings(self._send("GET", f"league/{lk}/settings"))
        parsed["league_key"] = parsed.get("league_key") or lk
        try:
            _write_private_atomic(cache_path, json.dumps(parsed).encode("utf-8"))
        except OSError:
            pass
        return parsed

    def resolve_league_and_leagues(self) -> tuple[str, list[dict[str, Any]]]:
        cfg = load_config()
        saved = str(cfg.get("league_key") or "").strip()
        leagues: list[dict[str, Any]] = []
        try:
            leagues = self.list_leagues()
        except HelperError:
            if not saved:
                raise
        if saved and LEAGUE_KEY_RE.fullmatch(saved):
            return saved, leagues
        if len(leagues) == 1 and leagues[0].get("league_key"):
            chosen = validate_league_key(leagues[0]["league_key"])
            cfg["league_key"] = chosen
            save_config(cfg)
            return chosen, leagues
        return "", leagues

    def snapshot(self, *, week: int | None = None, date_str: str | None = None, force: bool = False) -> dict[str, Any]:
        lk, leagues = self.resolve_league_and_leagues()
        if not lk:
            return {
                "ok": True,
                "configured": True,
                "loggedIn": True,
                "needsLeagueSelect": True,
                "leagues": leagues,
                "canWrite": auth_status().get("canWrite", False),
            }

        settings = self.get_settings(lk, force=force)
        smeta = _stat_meta_map(settings)
        standings = parse_standings(self._send("GET", f"league/{lk}/standings"))

        my_team_key = ""
        for tm in standings:
            if tm.get("is_mine") and tm.get("team_key"):
                my_team_key = str(tm["team_key"])
                break
        if my_team_key:
            cfg = load_config()
            tmap = dict(cfg.get("team_keys") or {})
            if tmap.get(lk) != my_team_key:
                tmap[lk] = my_team_key
                cfg["team_keys"] = tmap
                save_config(cfg)

        sb_path = f"league/{lk}/scoreboard" + (f";week={validate_week(week)}" if week is not None else "")
        scoreboard = parse_scoreboard(self._send("GET", sb_path), smeta)

        # Match standing records onto scoreboard teams when missing
        st_by_key = {tm["team_key"]: tm for tm in standings if tm.get("team_key")}
        for m in scoreboard.get("matchups") or []:
            for mt in m.get("teams") or []:
                ref = st_by_key.get(mt.get("team_key") or "")
                if ref:
                    if not mt.get("record"):
                        mt["record"] = ref.get("record") or ""
                    if not mt.get("rank"):
                        mt["rank"] = ref.get("rank") or 0
                    if ref.get("is_mine"):
                        mt["is_mine"] = True

        target_date = validate_iso_date(date_str) if date_str else datetime.date.today().isoformat()
        roster: dict[str, Any] = {"team_key": my_team_key, "date": target_date, "players": []}
        if my_team_key:
            roster = parse_roster(self._send("GET", f"team/{my_team_key}/roster;date={target_date}"))
            if not roster.get("date"):
                roster["date"] = target_date

        transactions = parse_transactions(self._send("GET", f"league/{lk}/transactions;count=20"))

        return {
            "ok": True,
            "configured": True,
            "loggedIn": True,
            "needsLeagueSelect": False,
            "canWrite": auth_status().get("canWrite", False),
            "league": settings,
            "leagues": leagues,
            "myTeamKey": my_team_key,
            "standings": standings,
            "scoreboard": scoreboard,
            "roster": roster,
            "transactions": transactions,
        }

    def fetch_roster(self, date_str: str) -> dict[str, Any]:
        target_date = validate_iso_date(date_str)
        lk, _ = self.resolve_league_and_leagues()
        if not lk:
            raise HelperError("Select a Yahoo league first")
        cfg = load_config()
        tkey = str((cfg.get("team_keys") or {}).get(lk) or "")
        if not tkey or not TEAM_KEY_RE.fullmatch(tkey):
            standings = parse_standings(self._send("GET", f"league/{lk}/standings"))
            for tm in standings:
                if tm.get("is_mine") and tm.get("team_key"):
                    tkey = str(tm["team_key"])
                    break
        if not tkey:
            raise HelperError("Could not find your team in this league")
        roster = parse_roster(self._send("GET", f"team/{tkey}/roster;date={target_date}"))
        if not roster.get("date"):
            roster["date"] = target_date
        return {"ok": True, "roster": roster}

    def search_players(
        self,
        *,
        status: str = "FA",
        position: str | None = None,
        query: str | None = None,
        count: int = 25,
    ) -> dict[str, Any]:
        lk, _ = self.resolve_league_and_leagues()
        if not lk:
            raise HelperError("Select a Yahoo league first")
        st = str(status or "FA").strip().upper()
        if st not in PLAYER_STATUSES:
            st = "FA"
        filters = [f"status={st}"]
        if position and str(position).strip() and str(position).strip().upper() != "ALL":
            filters.append("position=" + validate_position(position))
        if query and str(query).strip():
            filters.append("search=" + urllib.parse.quote(validate_search_text(query), safe=""))
        if st in {"FA", "A", "W"}:
            filters.append("sort=AR")
        cnt = max(1, min(25, int(count)))
        filters.append("start=0")
        filters.append(f"count={cnt}")
        settings = self.get_settings(lk)
        smeta = _stat_meta_map(settings)
        path = f"league/{lk}/players;" + ";".join(filters) + ";out=percent_owned,ownership"
        players = parse_players(self._send("GET", path), smeta)
        return {"ok": True, "players": players, "status": st}

    def set_lineup(self, date_str: str, moves: list[dict[str, Any]]) -> dict[str, Any]:
        if not auth_status().get("canWrite"):
            raise HelperError("Connected in read-only mode (fspt-r). Switch scope to fspt-w in Settings to edit lineups.")
        lk, _ = self.resolve_league_and_leagues()
        if not lk:
            raise HelperError("Select a Yahoo league first")
        cfg = load_config()
        tkey = str((cfg.get("team_keys") or {}).get(lk) or "")
        if not tkey:
            standings = parse_standings(self._send("GET", f"league/{lk}/standings"))
            for tm in standings:
                if tm.get("is_mine") and tm.get("team_key"):
                    tkey = str(tm["team_key"])
                    break
        if not tkey:
            raise HelperError("Could not find your team key")
        xml_body = build_lineup_xml(date_str, moves)
        self._send("PUT", f"team/{validate_team_key(tkey)}/roster", body=xml_body)
        roster = parse_roster(self._send("GET", f"team/{tkey}/roster;date={validate_iso_date(date_str)}"))
        if not roster.get("date"):
            roster["date"] = validate_iso_date(date_str)
        return {"ok": True, "roster": roster}

    def add_or_drop(
        self,
        add_player_key: str | None = None,
        drop_player_key: str | None = None,
        faab_bid: Any = None,
    ) -> dict[str, Any]:
        if not auth_status().get("canWrite"):
            raise HelperError("Connected in read-only mode (fspt-r). Switch scope to fspt-w in Settings to make roster moves.")
        lk, _ = self.resolve_league_and_leagues()
        if not lk:
            raise HelperError("Select a Yahoo league first")
        cfg = load_config()
        tkey = str((cfg.get("team_keys") or {}).get(lk) or "")
        if not tkey:
            standings = parse_standings(self._send("GET", f"league/{lk}/standings"))
            for tm in standings:
                if tm.get("is_mine") and tm.get("team_key"):
                    tkey = str(tm["team_key"])
                    break
        if not tkey:
            raise HelperError("Could not find your team key")
        xml_body = build_add_drop_xml(tkey, add_player_key, drop_player_key, faab_bid)
        self._send("POST", f"league/{lk}/transactions", body=xml_body)
        return {"ok": True}


# ==================== BOUNDED CLIPBOARD PASTE ====================


def read_clipboard_bounded() -> dict[str, Any]:
    try:
        proc = subprocess.run(
            ["wl-paste", "--no-newline"],
            capture_output=True,
            timeout=1.5,
            check=False,
        )
    except Exception:
        return {"ok": False, "error": "Clipboard helper unavailable"}
    if proc.returncode != 0:
        return {"ok": False, "error": "Clipboard is empty"}
    raw = proc.stdout[: MAX_PASTE_BYTES + 1]
    if len(raw) > MAX_PASTE_BYTES:
        return {"ok": False, "error": "Clipboard text too long"}
    txt = raw.decode("utf-8", errors="ignore").strip()
    txt = re.sub(r"[\x00-\x1f\x7f]", "", txt)
    if not txt:
        return {"ok": False, "error": "Clipboard is empty"}
    return {"ok": True, "text": txt}


# ==================== CLI ENTRYPOINT ====================


def _read_stdin_json() -> dict[str, Any]:
    raw = sys.stdin.read(MAX_STDIN_BYTES + 1)
    if len(raw) > MAX_STDIN_BYTES:
        raise HelperError("Input payload too large")
    obj = json.loads(raw or "{}")
    if not isinstance(obj, dict):
        raise HelperError("Invalid JSON input object")
    return obj


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="FantasyLens Yahoo Fantasy Basketball helper")
    sub = parser.add_subparsers(dest="cmd", required=True)
    sub.add_parser("status")
    sub.add_parser("save-app")
    login_p = sub.add_parser("login")
    login_p.add_argument("--timeout", type=int, default=180)
    sub.add_parser("logout")
    sub.add_parser("select-league")
    snap_p = sub.add_parser("snapshot")
    snap_p.add_argument("--week", type=int, default=None)
    snap_p.add_argument("--date", type=str, default=None)
    snap_p.add_argument("--force", action="store_true")
    ros_p = sub.add_parser("roster")
    ros_p.add_argument("--date", required=True)
    pl_p = sub.add_parser("players")
    pl_p.add_argument("--status", default="FA")
    pl_p.add_argument("--position", default="")
    pl_p.add_argument("--query", default="")
    pl_p.add_argument("--count", type=int, default=25)
    sub.add_parser("set-lineup")
    sub.add_parser("add-drop")
    sub.add_parser("paste")

    args = parser.parse_args(argv)
    try:
        if args.cmd == "status":
            print(json.dumps(auth_status()))
            return 0
        if args.cmd == "save-app":
            p = _read_stdin_json()
            res = save_app(
                str(p.get("client_id") or ""),
                str(p.get("client_secret") or ""),
                str(p.get("redirect_uri") or DEFAULT_REDIRECT),
                str(p.get("scope") or DEFAULT_SCOPE),
            )
            print(json.dumps(res))
            return 0
        if args.cmd == "login":
            res = run_oauth_login(args.timeout)
            print(json.dumps(res))
            return 0
        if args.cmd == "logout":
            clear_tokens()
            print(json.dumps(auth_status()))
            return 0
        if args.cmd == "select-league":
            p = _read_stdin_json()
            res = FantasyClient().select_league(str(p.get("league_key") or ""))
            print(json.dumps(res))
            return 0
        if args.cmd == "snapshot":
            res = FantasyClient().snapshot(week=args.week, date_str=args.date, force=bool(args.force))
            print(json.dumps(res))
            return 0
        if args.cmd == "roster":
            res = FantasyClient().fetch_roster(args.date)
            print(json.dumps(res))
            return 0
        if args.cmd == "players":
            res = FantasyClient().search_players(
                status=args.status,
                position=args.position or None,
                query=args.query or None,
                count=args.count,
            )
            print(json.dumps(res))
            return 0
        if args.cmd == "set-lineup":
            p = _read_stdin_json()
            res = FantasyClient().set_lineup(str(p.get("date") or ""), p.get("moves") or [])
            print(json.dumps(res))
            return 0
        if args.cmd == "add-drop":
            p = _read_stdin_json()
            res = FantasyClient().add_or_drop(
                add_player_key=p.get("add_player_key") or None,
                drop_player_key=p.get("drop_player_key") or None,
                faab_bid=p.get("faab_bid"),
            )
            print(json.dumps(res))
            return 0
        if args.cmd == "paste":
            print(json.dumps(read_clipboard_bounded()))
            return 0
    except HelperError as exc:
        print(json.dumps({"ok": False, "error": _trunc(str(exc), 150)}))
        return 1
    except Exception:
        print(json.dumps({"ok": False, "error": "Unexpected Yahoo Fantasy helper error"}))
        return 1
    return 1


if __name__ == "__main__":
    raise SystemExit(main())
