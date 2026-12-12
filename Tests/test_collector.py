"""只使用固定的模拟数据，不会访问服务器或用户配置。"""
from pathlib import Path
from unittest.mock import patch
import datetime as dt
import json
import subprocess
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "Sources"))
import collector as c


class CollectorTests(unittest.TestCase):
    def test_names(self):
        self.assertEqual(c.watched_units(["ssh", "ssh.service", "daily.timer", "api.socket", "worker@3"]),
                         ["ssh.service", "daily.timer", "api.socket", "worker@3.service"])

    def test_rejected_names(self):
        for name in ("", "-h", "../abc", "*.service", "name with spaces", "ntp\n", "a"*81, False, "$(uname)"):
            with self.subTest(name=name), self.assertRaises(ValueError):
                c.watched_units([name])
        with self.assertRaises(ValueError):
            c.watched_units(["x"] * 25)

    def test_no_service_runs_without_selection(self):
        with patch.object(c,"command") as run:
            self.assertEqual(c.unit_states([]), {})
            run.assert_not_called()

    def test_alias_and_no_unrelated_text(self):
        result = ("Id=sshd.service\nNames=sshd.service ssh.service\nLoadState=loaded\n"
                  "ActiveState=active\nMemoryCurrent=514\nDescription=DO_NOT_COPY\n\n"
                  "Id=unknown.service\nLoadState=not-found\nActiveState=inactive\n")
        with patch.object(c,"command",return_value=result):
            data = c.unit_states(["ssh","unknown"])
            self.assertEqual(set(data), {"ssh.service","unknown.service"})
            self.assertEqual(data["ssh.service"]["memory"], 514)
            self.assertEqual(data["unknown.service"], {})
            self.assertNotIn("DO_NOT_COPY", str(data))

    def test_missing_systemd(self):
        with patch.object(c.Path,"is_dir", return_value=False), patch.object(c,"command") as run:
            self.assertEqual(c.system_checks(), {"systemd":False})
            run.assert_not_called()

    def test_missing_check_is_not_zero(self):
        with patch.object(c.Path,"is_dir", return_value=True), patch.object(c,"command",return_value=None):
            self.assertIsNone(c.system_checks()["failed"])
            self.assertIsNone(c.system_checks()["synced"])

    def test_failed_count(self):
        with patch.object(c.Path,"is_dir", return_value=True), patch.object(c,"command",side_effect=["one\ntwo","yes"]):
            self.assertEqual(c.system_checks(), {"systemd":True,"failed":2,"synced":True})

    def test_rate(self):
        self.assertEqual(c.rate(3000,1000,2),1000)
        for first, last, duration in ((0,10,1), (None,0,1), (50,None,1), (50,0,0)):
            self.assertIsNone(c.rate(first,last,duration))

    def test_utc_samples(self):
        row = {"timestamp":{"date":"2026-01-02","time":"03:04:05","utc":1},
               "cpu-load":[{"cpu":"all","idle":70,"iowait":4,"steal":1}],
               "memory":{"avail":256},
               "network":{"net-dev":[{"iface":"eth0","rxkB":2,"txkB":1}]}}
        v = c.historical_point(row,1024*1024,"eth0")
        self.assertEqual(v["time"],int(dt.datetime(2026,1,2,3,4,5,tzinfo=dt.timezone.utc).timestamp()))
        self.assertEqual([v["cpu"],v["ram"],v["download"],v["upload"]],[25,75,2048,1024])
        self.assertIsNone(c.historical_point(row,1024*1024,"other")["upload"])
        row["memory"]["avail"] = 9999
        with self.assertRaises(ValueError):
            c.historical_point(row,1024*1024,"eth0")

    def test_history_optional(self):
        with tempfile.TemporaryDirectory() as tmp, patch.object(c,"HISTORY_DIRS",(Path(tmp),)):
            self.assertEqual(c.history(1024,"eth0",1800000000),[])

    def test_safe_numbers(self):
        for raw in ("-1", "1e3", "0x1", 1, "2"*30, "18446744073709551615"):
            self.assertIsNone(c.digits(raw))
        self.assertEqual(c.digits("514"),514)

    def test_network_route_priority(self):
        data = ("header\neth1 00000000 0 0 0 0 99 00000000\n"
                "eth2 00000000 0 0 0 0 10 00000000\n")
        with patch.object(c.Path,"read_text",return_value=data):
            self.assertEqual(c.main_interface(),"eth2")

    def test_v6_only(self):
        with patch.object(c.Path,"read_text",side_effect=[OSError(), "0"*32 + " 00 0 0 0 0 0 0 0 en0\n"]):
            self.assertEqual(c.main_interface(),"en0")

    def test_partial_os_release(self):
        with patch.object(c.Path,"read_text",return_value='ID=example\nPRETTY_NAME="Distro 12"\n'):
            self.assertEqual(c.system_name(),"Distro 12")
        with patch.object(c.Path,"read_text",side_effect=OSError()):
            self.assertEqual(c.system_name(),"Linux")

    def test_unavailable_child(self):
        with patch.object(subprocess,"run",side_effect=FileNotFoundError()):
            self.assertIsNone(c.command(["missing"]))
        with patch.object(subprocess,"run",side_effect=subprocess.TimeoutExpired([],1)):
            self.assertIsNone(c.command(["timeout"]))

    def test_resources(self):
        first = (0,[10,0,5,75,4,0,2,4],100,200)
        last = (1,[30,0,15,137,8,0,4,6],200,250)
        with patch.object(c,"counters",return_value=last), patch.object(c.time,"sleep"), \
                patch.object(c.Path,"read_text",return_value="MemTotal: 200 kB\nMemAvailable: 80 kB\nSwapTotal: 0 kB\nSwapFree: 0 kB\n"):
            v = c.resources("eth0",first)
            self.assertEqual([v["cpu"],v["wait"],v["steal"]],[32,4,2])
            self.assertEqual([v["download"],v["upload"],v["available"]],[100,50,80*1024])


if __name__ == "__main__":
    unittest.main()
