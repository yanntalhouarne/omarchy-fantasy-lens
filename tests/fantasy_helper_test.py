import json
import os
import stat
import sys
import tempfile
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "helpers"))
import fantasy_helper as fh


class FantasyHelperTests(unittest.TestCase):
    def setUp(self) -> None:
        self.tmp = tempfile.TemporaryDirectory()
        self._old_home = os.environ.get("YAHOO_FANTASY_HOME")
        self._old_cache = os.environ.get("YAHOO_FANTASY_CACHE")
        os.environ["YAHOO_FANTASY_HOME"] = os.path.join(self.tmp.name, "cfg")
        os.environ["YAHOO_FANTASY_CACHE"] = os.path.join(self.tmp.name, "cache")

    def tearDown(self) -> None:
        if self._old_home is None:
            os.environ.pop("YAHOO_FANTASY_HOME", None)
        else:
            os.environ["YAHOO_FANTASY_HOME"] = self._old_home
        if self._old_cache is None:
            os.environ.pop("YAHOO_FANTASY_CACHE", None)
        else:
            os.environ["YAHOO_FANTASY_CACHE"] = self._old_cache
        self.tmp.cleanup()

    def test_save_app_permissions_and_no_secret_leak(self) -> None:
        res = fh.save_app("my-client-id", "super-secret-value", "oob", "fspt-w")
        self.assertTrue(res["ok"])
        self.assertTrue(res["configured"])
        self.assertFalse(res["loggedIn"])
        self.assertNotIn("super-secret-value", json.dumps(res))
        self.assertTrue(res["authorizeUrl"].startswith("https://api.login.yahoo.com/oauth2/request_auth?"))
        self.assertIn("redirect_uri=oob", res["authorizeUrl"])

        st = os.stat(fh._config_path())
        self.assertEqual(stat.S_IMODE(st.st_mode), 0o600)

        url = fh.build_authorize_url("my-client-id", "oob", "fspt-r")
        self.assertTrue(url.startswith("https://api.login.yahoo.com/oauth2/request_auth?"))
        self.assertNotIn("super-secret-value", url)
        self.assertIn("scope=fspt-r", url)

    def test_strict_validators_reject_injection(self) -> None:
        for bad_lk in ("", "454.l.123/evil", "../league", "454.l.123;week=1"):
            with self.assertRaises(fh.HelperError):
                fh.validate_league_key(bad_lk)
        for bad_redir in ("https://evil.example/callback", "http://127.0.0.1:8765/callback", "https://127.0.0.1:80/callback"):
            with self.assertRaises(fh.HelperError):
                fh.validate_redirect(bad_redir)
        self.assertEqual(fh.validate_redirect("oob"), "oob")
        self.assertEqual(fh.validate_redirect("https://127.0.0.1:8765/callback"), "https://127.0.0.1:8765/callback")
        for bad_code in ("", "   ", "abc def"):
            with self.assertRaises(fh.HelperError):
                fh.validate_auth_code(bad_code)
        self.assertEqual(fh.validate_auth_code("ab3cd9z"), "ab3cd9z")
        with self.assertRaises(fh.HelperError):
            fh._https_request("http://fantasysports.yahooapis.com/fantasy/v2", fh.API_HOST)
        with self.assertRaises(fh.HelperError):
            fh._https_request("https://evil.example/fantasy/v2", fh.API_HOST)

    def test_xml_builders_and_parsers(self) -> None:
        lineup_xml = fh.build_lineup_xml("2026-12-19", [{"player_key": "454.p.6022", "position": "PG"}])
        self.assertIn("<date>2026-12-19</date>", lineup_xml)
        self.assertIn("<player_key>454.p.6022</player_key>", lineup_xml)
        self.assertIn("<position>PG</position>", lineup_xml)

        tx_xml = fh.build_add_drop_xml("454.l.88214.t.3", "454.p.6612", "454.p.6708", 12)
        self.assertIn("<type>add/drop</type>", tx_xml)
        self.assertIn("<faab_bid>12</faab_bid>", tx_xml)

        # Parse Yahoo nested fantasy_content scoreboard & standings
        settings_raw = {
            "fantasy_content": {
                "league": [
                    {"league_key": "454.l.88214", "name": "Heat League", "scoring_type": "head", "current_week": 9, "url": "https://basketball.fantasysports.yahoo.com/nba/88214"},
                    {
                        "settings": [{
                            "roster_positions": {"0": {"roster_position": {"position": "PG", "count": 1}}, "count": 1},
                            "stat_categories": {
                                "stats": {
                                    "0": {"stat": {"stat_id": 12, "name": "Points", "display_name": "PTS", "enabled": "1", "sort_order": "1"}},
                                    "1": {"stat": {"stat_id": 19, "name": "Turnovers", "display_name": "TO", "enabled": "1", "sort_order": "0"}},
                                    "count": 2,
                                }
                            },
                        }]
                    },
                ]
            }
        }
        settings = fh.parse_settings(settings_raw)
        self.assertEqual(settings["name"], "Heat League")
        self.assertEqual(settings["stat_categories"][1]["display_name"], "TO")
        self.assertTrue(settings["stat_categories"][1]["lowerBetter"])


if __name__ == "__main__":
    unittest.main()
