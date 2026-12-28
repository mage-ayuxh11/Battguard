import datetime as dt
import importlib.machinery
import importlib.util
import re
import signal
import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace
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


def write_proc_entry(
    proc_root: Path,
    pid: int,
    cmdline_parts: list,
    comm: str,
    ppid: int = 1,
    starttime: str = "1000",
    exe_target: Path = None,
    uid: int = 1000,
    environ: bytes = b"",
) -> Path:
    pdir = proc_root / str(pid)
    pdir.mkdir(parents=True, exist_ok=True)
    raw = b"\x00".join(p.encode("utf-8") for p in cmdline_parts) + b"\x00"
    (pdir / "cmdline").write_bytes(raw)
    (pdir / "comm").write_text(comm, encoding="utf-8")
    # /proc/<pid>/stat: pid (comm) state ppid pgrp ... field22(starttime at index 19 after ') ')
    rest = ["S", str(ppid)] + ["0"] * 17 + [starttime]
    (pdir / "stat").write_text(f"{pid} ({comm}) " + " ".join(rest), encoding="utf-8")
    (pdir / "status").write_text(f"Name:\t{comm}\nUid:\t{uid}\t{uid}\t{uid}\t{uid}\n", encoding="utf-8")
    (pdir / "environ").write_bytes(environ)
    if exe_target is not None:
        (pdir / "exe").symlink_to(exe_target)
    return pdir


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
            self.assertEqual(report.find_battery(ps_root), bat0)
            self.assertTrue(watch.on_battery(ps_root))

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

    def test_peripheral_device_scope_battery_ignored(self):
        with tempfile.TemporaryDirectory() as td:
            ps_root = Path(td)
            # Desktop PC with wireless mouse (scope=Device) discharging and no AC adapter
            write_ps_node(
                ps_root,
                "hidpp_battery_0",
                {"type": "Battery", "scope": "Device\n", "status": "Discharging", "capacity": "55"},
            )
            self.assertFalse(watch.on_battery(ps_root))
            self.assertIsNone(report.find_battery(ps_root))
            self.assertTrue(report.is_ac_online(None, ps_root))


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

    def test_non_wine_processes_with_exe_args_not_detected(self):
        self.assertIsNone(watch.extract_game_exe(["grep", "game.exe", "notes.txt"]))
        self.assertIsNone(watch.extract_game_exe(["/usr/bin/vim", "SilverPalace-Win64-Shipping.exe"]))
        self.assertIsNone(watch.extract_game_exe(["cat", "C:\\Games\\eldenring.exe"]))

        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            proc_root = root / "proc"
            games_list = root / "games.list"
            games_list.write_text("cs2\n", encoding="utf-8")

            write_proc_entry(proc_root, 10, ["/bin/bash"], "bash", ppid=1)
            write_proc_entry(proc_root, 11, ["grep", "game.exe", "notes.txt"], "grep", ppid=10)
            write_proc_entry(proc_root, 12, ["nvim", "SilverPalace-Win64-Shipping.exe"], "nvim", ppid=10)

            self.assertEqual(watch.scan_games(proc_root=proc_root, games_list=games_list), [])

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
            self.assertIsNone(watch.extract_game_exe(["wine", f"C:\\Launcher\\{exe} --silent"]), exe)

    def test_proc_exe_and_steam_detection(self):
        steam_hit = watch.detect_game_from_process(
            42,
            ["/usr/bin/reaper", "SteamLaunch", "AppId=730", "--", "/games/cs2"],
        )
        self.assertEqual(steam_hit, (42, "steam:AppId=730", "Steam Game (AppId=730)"))

        custom = {"prismlauncher", "mgba-qt"}
        hit = watch.detect_game_from_process(
            77,
            ["/usr/bin/prismlauncher", "--launch", "Vanilla"],
            comm="prismlauncher-b",
            exe_path="/usr/bin/prismlauncher (deleted)",
            custom_games=custom,
        )
        self.assertEqual(hit, (77, "bin:prismlauncher", "prismlauncher"))

    def test_scan_games_mock_proc_tree_with_wine_ancestor(self):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            proc_root = root / "proc"
            games_list = root / "games.list"
            games_list.write_text("prismlauncher\n# comment\n", encoding="utf-8")

            # PID 100: Nadare / wineserver parent
            write_proc_entry(proc_root, 100, ["/opt/nadare/wineserver"], "wineserver", ppid=1)
            # PID 101: Child process whose argv[0] is Windows path without 'wine' token
            write_proc_entry(
                proc_root,
                101,
                ["Z:\\Games\\Silver Palace\\SilverPalace-Win64-Shipping.exe -dx12"],
                "SilverPalace-Wi",
                ppid=100,
            )
            # PID 102: Ignored launcher helper
            write_proc_entry(proc_root, 102, ["wine", "Z:\\Nadare\\nadare.exe --check-update"], "nadare.exe", ppid=100)
            # PID 103: Custom game matched via /proc/103/exe symlink
            bin_target = root / "prismlauncher"
            bin_target.write_text("", encoding="utf-8")
            write_proc_entry(
                proc_root,
                103,
                ["/opt/prism/prismlauncher"],
                "truncated-comm",
                ppid=1,
                exe_target=bin_target,
            )

            found = watch.scan_games(proc_root=proc_root, games_list=games_list)
            keys = {item[1] for item in found}
            self.assertEqual(keys, {"exe:silverpalace-win64-shipping.exe", "bin:prismlauncher"})

    def test_steam_parent_and_child_exe_deduplication(self):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            proc_root = root / "proc"
            games_list = root / "games.list"
            games_list.write_text("", encoding="utf-8")

            # Steam main process (not a game)
            write_proc_entry(proc_root, 100, ["/usr/bin/steam"], "steam", ppid=1, starttime="10")
            # Game 1 tree: SteamLaunch (200) -> proton (201) -> Game.exe (202)
            write_proc_entry(
                proc_root,
                200,
                ["/usr/bin/reaper", "SteamLaunch", "AppId=730", "--", "proton", "run"],
                "reaper",
                ppid=100,
                starttime="20",
            )
            write_proc_entry(proc_root, 201, ["/usr/bin/proton", "waitforexitandrun"], "proton", ppid=200, starttime="21")
            write_proc_entry(
                proc_root,
                202,
                ["wine64", "Z:\\Games\\Game\\SilverPalace-Win64-Shipping.exe -dx12"],
                "SilverPalace",
                ppid=201,
                starttime="22",
            )
            # Game 2 tree: separate Steam game under steam (100)
            write_proc_entry(
                proc_root,
                300,
                ["/usr/bin/reaper", "SteamLaunch", "AppId=570", "--", "dota2"],
                "reaper",
                ppid=100,
                starttime="30",
            )

            detected, ppid_map, starttimes = watch.scan_games_detailed(proc_root=proc_root, games_list=games_list)
            allowed_keys = set()
            allowed_pids = set()

            # Allow Game 1 parent -> must also allow child exe:silverpalace-win64-shipping.exe, but NOT AppId=570
            watch.allow_process_tree(200, detected, ppid_map, starttimes, allowed_keys, allowed_pids)
            unhandled = [
                (pid, k, n)
                for pid, k, n in detected
                if k not in allowed_keys and not watch._is_pid_allowed(pid, ppid_map, starttimes, allowed_pids)
            ]
            self.assertEqual([k for _, k, _ in unhandled], ["steam:AppId=570"])

            # Also verify child-first allow deduplicates parent SteamLaunch
            allowed_keys2 = set()
            allowed_pids2 = set()
            watch.allow_process_tree(202, detected, ppid_map, starttimes, allowed_keys2, allowed_pids2)
            unhandled2 = [
                (pid, k, n)
                for pid, k, n in detected
                if k not in allowed_keys2 and not watch._is_pid_allowed(pid, ppid_map, starttimes, allowed_pids2)
            ]
            self.assertEqual([k for _, k, _ in unhandled2], ["steam:AppId=570"])

    def test_prompt_user_safe_on_esc_close_and_timeout(self):
        with tempfile.TemporaryDirectory() as td:
            run_user = Path(td)
            u1000 = run_user / "1000"
            u1000.mkdir()
            (u1000 / "wayland-0").write_text("", encoding="utf-8")

            with mock.patch.object(watch.subprocess, "check_output", return_value="tester\n"):
                # Zenity: Esc/close (rc=1, empty stdout) and timeout (rc=5) must NOT kill (return True)
                with mock.patch.object(watch.shutil, "which", side_effect=lambda b: "/usr/bin/zenity" if b == "zenity" else None):
                    for rc, out in [(0, ""), (1, ""), (5, ""), (255, "")]:
                        with mock.patch.object(
                            watch.subprocess,
                            "run",
                            return_value=SimpleNamespace(returncode=rc, stdout=out),
                        ):
                            self.assertTrue(watch.prompt_user("SilverPalace", run_user_dir=run_user))

                    # Explicit Close Game button click returns False
                    with mock.patch.object(
                        watch.subprocess,
                        "run",
                        return_value=SimpleNamespace(returncode=1, stdout="Close Game (Plug In)\n"),
                    ):
                        self.assertFalse(watch.prompt_user("SilverPalace", run_user_dir=run_user))

                # KDialog: Yes (0), Cancel/Esc/close (2), unexpected (124) must NOT kill; No (1) kills
                with mock.patch.object(watch.shutil, "which", side_effect=lambda b: "/usr/bin/kdialog" if b == "kdialog" else None):
                    for rc in (0, 2, 124):
                        with mock.patch.object(watch.subprocess, "run", return_value=SimpleNamespace(returncode=rc)):
                            self.assertTrue(watch.prompt_user("SilverPalace", run_user_dir=run_user))

                    with mock.patch.object(watch.subprocess, "run", return_value=SimpleNamespace(returncode=1)):
                        self.assertFalse(watch.prompt_user("SilverPalace", run_user_dir=run_user))

    def test_prompt_user_fallback_and_uid_targeting(self):
        with tempfile.TemporaryDirectory() as td:
            run_user = Path(td)
            (run_user / "1000").mkdir()
            (run_user / "1000" / "wayland-0").write_text("", encoding="utf-8")
            (run_user / "1001").mkdir()
            (run_user / "1001" / "wayland-0").write_text("", encoding="utf-8")

            calls = []

            def fake_run(cmd, **kwargs):
                calls.append(cmd)
                if "zenity" in " ".join(cmd):
                    return SimpleNamespace(returncode=255, stdout="")
                return SimpleNamespace(returncode=1)

            with mock.patch.object(
                watch.subprocess,
                "check_output",
                side_effect=lambda c, **kw: f"user{c[-1]}\n",
            ):
                with mock.patch.object(
                    watch.shutil,
                    "which",
                    side_effect=lambda b: f"/usr/bin/{b}" if b in ("zenity", "kdialog") else None,
                ):
                    with mock.patch.object(watch.subprocess, "run", side_effect=fake_run):
                        decision = watch.prompt_user("Minecraft (Java)", owner_uid=1001, run_user_dir=run_user)
                        self.assertFalse(decision)
                        self.assertGreaterEqual(len(calls), 2)
                        # Owning UID session (1001 -> user1001) must be tried before 1000
                        self.assertIn("user1001", calls[0])
                        self.assertIn("zenity", " ".join(calls[0]))
                        self.assertIn("user1001", calls[1])
                        self.assertIn("kdialog", " ".join(calls[1]))

    def test_native_linux_java_minecraft_vs_generic_java(self):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            proc_root = root / "proc"
            games_list = root / "games.list"
            games_list.write_text("", encoding="utf-8")

            write_proc_entry(
                proc_root,
                401,
                ["/usr/bin/java", "-Xmx4G", "-jar", "/home/u/.minecraft/libraries/lwjgl/minecraft.jar"],
                "java",
                ppid=1,
            )
            write_proc_entry(
                proc_root,
                402,
                ["/usr/bin/java", "-jar", "/opt/gradle/gradle-daemon.jar"],
                "java",
                ppid=1,
            )
            write_proc_entry(
                proc_root,
                403,
                ["/usr/bin/java", "-jar", "/opt/eclipse/plugins/org.eclipse.equinox.launcher.jar"],
                "java",
                ppid=1,
            )

            found = watch.scan_games(proc_root=proc_root, games_list=games_list)
            self.assertEqual(found, [(401, "bin:minecraft-java", "Minecraft (Java)")])

    def test_battguard_allowed_env_skips_entire_steam_game_tree(self):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            proc_root = root / "proc"
            games_list = root / "games.list"
            games_list.write_text("", encoding="utf-8")

            write_proc_entry(proc_root, 100, ["/usr/bin/steam"], "steam", ppid=1, starttime="10")
            # Steam reaper parent of battguard-run -> wrapper/game carrying BATTGUARD_ALLOWED=1 -> child .exe
            write_proc_entry(
                proc_root,
                200,
                ["/usr/bin/reaper", "SteamLaunch", "AppId=730", "--", "battguard-run", "proton"],
                "reaper",
                ppid=100,
                starttime="20",
            )
            write_proc_entry(
                proc_root,
                201,
                ["/bin/sh", "launch.sh"],
                "sh",
                ppid=200,
                starttime="21",
                environ=b"PATH=/usr/bin\x00BATTGUARD_ALLOWED=1\x00",
            )
            write_proc_entry(
                proc_root,
                202,
                ["wine64", "Z:\\Games\\SilverPalace-Win64-Shipping.exe -dx12"],
                "wine64",
                ppid=201,
                starttime="22",
                environ=b"BATTGUARD_ALLOWED=1\x00",
            )
            # Sibling Steam game without BATTGUARD_ALLOWED=1 must still be detected
            write_proc_entry(
                proc_root,
                300,
                ["/usr/bin/reaper", "SteamLaunch", "AppId=570", "--", "dota2"],
                "reaper",
                ppid=100,
                starttime="30",
            )

            found = watch.scan_games(proc_root=proc_root, games_list=games_list)
            self.assertEqual(found, [(300, "steam:AppId=570", "Steam Game (AppId=570)")])

    def test_terminate_game_targets_aborts_on_ac_and_pid_reuse(self):
        with tempfile.TemporaryDirectory() as td:
            proc_root = Path(td)
            write_proc_entry(proc_root, 500, ["wine", "Game.exe"], "Game", ppid=1, starttime="111")
            write_proc_entry(proc_root, 501, ["bash"], "bash", ppid=1, starttime="999")  # PID reused

            unhandled = [(500, "exe:game.exe", "Game.exe"), (501, "exe:game.exe", "Game.exe")]
            starttimes = {500: "111", 501: "222"}

            killed = []
            # If AC plugged back in before kill -> abort
            res_ac = watch.terminate_game_targets(
                "exe:game.exe",
                unhandled,
                starttimes,
                on_battery_fn=lambda: False,
                proc_root=proc_root,
                kill_fn=lambda p, s: killed.append((p, s)),
                sleep_fn=lambda _: None,
            )
            self.assertFalse(res_ac)
            self.assertEqual(killed, [])

            # On battery -> only PID 500 with matching starttime is killed; PID 501 (reused) is skipped
            res_batt = watch.terminate_game_targets(
                "exe:game.exe",
                unhandled,
                starttimes,
                on_battery_fn=lambda: True,
                proc_root=proc_root,
                kill_fn=lambda p, s: killed.append((p, s)),
                sleep_fn=lambda _: None,
            )
            self.assertTrue(res_batt)
            self.assertEqual(killed, [(500, signal.SIGTERM), (500, signal.SIGKILL)])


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

            sys_csv.write_bytes(b"\xff\xfe\x00invalid-utf8\n")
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
