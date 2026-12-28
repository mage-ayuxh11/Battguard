import datetime as dt
import importlib.machinery
import importlib.util
import re
import tempfile
import unittest
from pathlib import Path
from unittest import mock

REPO_ROOT = Path(__file__).resolve().parent.parent


def load_script_module(name: str, path: Path):
    loader = importlib.machinery.SourceFileLoader(name, str(path))
    spec = importlib.util.spec_from_loader(name, loader)
    mod = importlib.util.module_from_spec(spec)
    loader.exec_module(mod)
    return mod


watch = load_script_module("battguard_watch", REPO_ROOT / "linux" / "bin" / "battguard-watch")
report = load_script_module("battguard_report", REPO_ROOT / "linux" / "bin" / "battguard-report.py")


def write_ps_node(ps_root: Path, name: str, files: dict) -> Path:
    node = ps_root / name
    node.mkdir(parents=True, exist_ok=True)
    for key, val in files.items():
        (node / key).write_text(str(val), encoding="utf-8")
    return node


class TestPowerSupplyFixtures(unittest.TestCase):
    def test_single_battery_and_mains_ac(self):
        with tempfile.TemporaryDirectory() as td:
            ps_root = Path(td)
            bat = write_ps_node(
                ps_root,
                "BAT0",
                {"type": "Battery", "status": "Discharging", "capacity": "72"},
            )
            write_ps_node(ps_root, "AC", {"type": "Mains", "online": "0"})

            self.assertEqual(report.find_battery(ps_root), bat)
            self.assertTrue(watch.on_battery(ps_root))
            self.assertFalse(report.is_ac_online(bat, ps_root))

            (ps_root / "AC" / "online").write_text("1", encoding="utf-8")
            self.assertFalse(watch.on_battery(ps_root))
            self.assertTrue(report.is_ac_online(bat, ps_root))

    def test_dual_thinkpad_bat0_and_bat1(self):
        with tempfile.TemporaryDirectory() as td:
            ps_root = Path(td)
            bat0 = write_ps_node(
                ps_root,
                "BAT0",
                {"type": "Battery", "status": "Not charging", "capacity": "80"},
            )
            write_ps_node(
                ps_root,
                "BAT1",
                {"type": "Battery", "status": "Discharging", "capacity": "45"},
            )
            # Without AC node, BAT1 Discharging still means on battery
            self.assertEqual(report.find_battery(ps_root), bat0)
            self.assertTrue(watch.on_battery(ps_root))

            # With AC Mains online=1 -> plugged in; online=0 -> on battery
            write_ps_node(ps_root, "AC", {"type": "Mains", "online": "1"})
            self.assertFalse(watch.on_battery(ps_root))
            self.assertTrue(report.is_ac_online(bat0, ps_root))

            (ps_root / "AC" / "online").write_text("0", encoding="utf-8")
            self.assertTrue(watch.on_battery(ps_root))
            self.assertFalse(report.is_ac_online(bat0, ps_root))

    def test_hp_bios_managed_charge_limit(self):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            ps_root = root / "power_supply"
            bat = write_ps_node(ps_root, "BAT0", {"type": "Battery", "status": "Full"})
            vendor = root / "sys_vendor"
            vendor.write_text("HP\n", encoding="utf-8")

            limit_val, limit_sub = report.read_charge_limit(bat, vendor_path=vendor)
            self.assertEqual(limit_val, "BIOS Managed")
            self.assertEqual(limit_sub, "HP firmware care")

    def test_multi_ac_usb_pd_and_mains(self):
        with tempfile.TemporaryDirectory() as td:
            ps_root = Path(td)
            bat = write_ps_node(ps_root, "BAT0", {"type": "Battery", "status": "Charging"})
            write_ps_node(ps_root, "ACAD", {"type": "Mains", "online": "0"})
            write_ps_node(ps_root, "ucsi-source-psy-USBC000:001", {"type": "USB_PD", "online": "1"})

            self.assertFalse(watch.on_battery(ps_root))
            self.assertTrue(report.is_ac_online(bat, ps_root))

            (ps_root / "ucsi-source-psy-USBC000:001" / "online").write_text("0", encoding="utf-8")
            self.assertTrue(watch.on_battery(ps_root))
            self.assertFalse(report.is_ac_online(bat, ps_root))


class TestWatcherDetection(unittest.TestCase):
    def test_nadare_silver_palace_proton_combined_cmdline(self):
        parts = [
            "/home/user/.local/share/nadare/wine/bin/wine64",
            "Z:\\Games\\Silver Palace\\SilverPalace-Win64-Shipping.exe -dx12 -nohmd",
        ]
        self.assertEqual(watch.extract_game_exe(parts), "SilverPalace-Win64-Shipping.exe")

        quoted_parts = [
            "/usr/bin/proton",
            "waitforexitandrun",
            'nadare.exe --launch "Z:\\Games\\Silver Palace\\SilverPalace-Win64-Shipping.exe" -dx12',
        ]
        self.assertEqual(watch.extract_game_exe(quoted_parts), "SilverPalace-Win64-Shipping.exe")

        eq_parts = ["wine", "--exe=/home/u/Games/SilverPalace-Win64-Shipping.exe -dx12"]
        self.assertEqual(watch.extract_game_exe(eq_parts), "SilverPalace-Win64-Shipping.exe")

    def test_ignored_launchers_excluded(self):
        ignored = [
            "nadare.exe",
            "epicwebhelper.exe",
            "crashhandler.exe",
            "updater.exe",
            "setup.exe",
            "vgc.exe",
            "steamwebhelper.exe",
            "eosoverlayrenderer-win64-shipping.exe",
            "crashreportclient.exe",
            "unitycrashhandler64.exe",
        ]
        for exe in ignored:
            self.assertIsNone(watch.extract_game_exe([f"C:\\Launcher\\{exe} --silent"]), exe)

    def test_proc_exe_and_steam_detection(self):
        steam_hit = watch.detect_game_from_process(
            42,
            ["/usr/bin/reaper", "SteamLaunch", "AppId=730", "--", "/games/cs2"],
        )
        self.assertEqual(steam_hit, (42, "steam:AppId=730", "Steam Game (AppId=730)"))

        custom = {"prismlauncher", "mgba-qt"}
        # Truncated /proc/<pid>/comm (15 chars) rescued by /proc/<pid>/exe
        hit = watch.detect_game_from_process(
            77,
            ["/usr/bin/prismlauncher", "--launch", "Vanilla"],
            comm="prismlauncher-b",
            exe_path="/usr/bin/prismlauncher (deleted)",
            custom_games=custom,
        )
        self.assertEqual(hit, (77, "bin:prismlauncher", "prismlauncher"))

    def test_scan_games_mock_proc_tree(self):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            proc_root = root / "proc"
            games_list = root / "games.list"
            games_list.write_text("prismlauncher\n# comment\n", encoding="utf-8")

            # PID 101: Silver Palace via Nadare combined token
            p101 = proc_root / "101"
            p101.mkdir(parents=True)
            (p101 / "cmdline").write_bytes(
                b"wine64\x00Z:\\Games\\Silver Palace\\SilverPalace-Win64-Shipping.exe -dx12\x00"
            )
            (p101 / "comm").write_text("wine64-preloader", encoding="utf-8")

            # PID 102: Ignored launcher helper
            p102 = proc_root / "102"
            p102.mkdir(parents=True)
            (p102 / "cmdline").write_bytes(b"Z:\\Nadare\\nadare.exe --check-update\x00")
            (p102 / "comm").write_text("nadare.exe", encoding="utf-8")

            # PID 103: Custom game matched via /proc/103/exe symlink
            p103 = proc_root / "103"
            p103.mkdir(parents=True)
            bin_target = root / "prismlauncher"
            bin_target.write_text("", encoding="utf-8")
            (p103 / "cmdline").write_bytes(b"/opt/prism/prismlauncher\x00")
            (p103 / "comm").write_text("truncated-comm", encoding="utf-8")
            (p103 / "exe").symlink_to(bin_target)

            found = watch.scan_games(proc_root=proc_root, games_list=games_list)
            keys = {item[1] for item in found}
            self.assertEqual(keys, {"exe:silverpalace-win64-shipping.exe", "bin:prismlauncher"})


class TestReportLogicAndResilience(unittest.TestCase):
    def test_forecast_gated_under_30_days(self):
        start = dt.date(2026, 1, 1)
        daily = [
            ((start + dt.timedelta(days=i)).strftime("%Y-%m-%d"), 99.0 - i * 0.2, 70.0, 1)
            for i in range(15)
        ]
        msg = report.compute_forecast(daily)
        self.assertIn("30+ days", msg)
        self.assertIn("2–5%", msg)
        self.assertNotIn("/ month", msg)
        self.assertNotIn("projected to hit 70%", msg)

    def test_forecast_projects_at_35_plus_days_with_caveat(self):
        start = dt.date(2026, 1, 1)
        daily = [
            ((start + dt.timedelta(days=i)).strftime("%Y-%m-%d"), 95.0 - i * 0.1, 70.0, 1)
            for i in range(36)
        ]
        msg = report.compute_forecast(daily)
        self.assertIn("Degrading ~", msg)
        self.assertIn("/ month", msg)
        self.assertIn("projected to hit 70%", msg)
        self.assertIn("2–5%", msg)

    def test_corrupt_csv_and_invalid_utf8_resilience(self):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            sys_csv = root / "sys.csv"
            usr_csv = root / "usr.csv"

            # Corrupt UTF-8 bytes in sys_csv must be skipped safely
            sys_csv.write_bytes(b"\xff\xfe\x00invalid-utf8\n")
            # Mixed valid and malformed rows in usr_csv
            usr_csv.write_text(
                "timestamp,event,status,ac_online,capacity_pct,energy_full_mwh,energy_design_mwh,health_pct,cycle_count,power_mw,voltage_mv\n"
                "not-a-timestamp,daily,Full,1,100,50000,60000,83.3,10,0,12000\n"
                "2026-06-01 12:00:00,daily,Discharging,0,badfloat,50000,60000,83.3,10,12000,11500\n"
                "2026-06-02 12:00:00,ac-plug,Charging,1,55,50100,60000,83.5,11,15000,12100\n",
                encoding="utf-8",
            )

            with mock.patch.object(report, "SYSTEM_CSV", sys_csv), mock.patch.object(report, "USER_CSV", usr_csv):
                rows = report.load_history()

            self.assertEqual(len(rows), 2)
            self.assertIsNone(rows[0]["capacity_pct"])
            self.assertEqual(rows[1]["capacity_pct"], 55.0)
            self.assertEqual(rows[1]["cycle_count"], 11)

    def test_nice_axis_scale_zero_and_negative(self):
        top, ticks = report.nice_axis_scale(0)
        self.assertGreater(top, 0)
        self.assertEqual(ticks[0], 0)
        self.assertEqual(ticks[-1], top)

        top_neg, ticks_neg = report.nice_axis_scale(-12.5)
        self.assertGreater(top_neg, 0)
        self.assertEqual(ticks_neg[0], 0)

    def test_format_hm_rounding(self):
        self.assertEqual(report.format_hm(0.0), (0, 0))
        self.assertEqual(report.format_hm(1.9999), (2, 0))
        self.assertEqual(report.format_hm(2.5), (2, 30))

    def test_linux_windows_json_schema_key_parity(self):
        snap = report.read_live_snapshot("json")
        linux_top_keys = set(snap.keys())
        linux_meta_keys = set(snap["meta"].keys())

        ps_text = (REPO_ROOT / "windows" / "scripts" / "battguard-report.ps1").read_text(encoding="utf-8")
        block_match = re.search(
            r"\$JsonSnap\s*=\s*\[ordered\]@\{(?P<body>.*?)\n\s*\}\s*\n\s*\$JsonSnap\s*\|\s*ConvertTo-Json",
            ps_text,
            re.DOTALL,
        )
        self.assertIsNotNone(block_match, "Could not locate $JsonSnap block in Windows report script")
        body = block_match.group("body")

        meta_match = re.search(r"meta\s*=\s*\[ordered\]@\{(?P<meta>.*?)\n\s*\}", body, re.DOTALL)
        self.assertIsNotNone(meta_match, "Could not locate meta block in Windows $JsonSnap")

        body_without_meta = body[: meta_match.start()] + body[meta_match.end() :]
        win_top_keys = set(re.findall(r"^\s*([a-z_]+)\s*=", body_without_meta, re.MULTILINE))
        win_top_keys.add("meta")
        win_meta_keys = set(re.findall(r"^\s*([a-z_]+)\s*=", meta_match.group("meta"), re.MULTILINE))

        self.assertEqual(linux_top_keys, win_top_keys)
        self.assertEqual(linux_meta_keys, win_meta_keys)


if __name__ == "__main__":
    unittest.main()
