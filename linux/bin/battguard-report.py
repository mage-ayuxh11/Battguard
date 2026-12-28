#!/usr/bin/env python3
import argparse
import csv
import datetime as dt
try:
    import fcntl
except ImportError:
    fcntl = None
import glob
import html
import json
import math
import os
import platform
import re
import subprocess
import tempfile
from pathlib import Path

SYSTEM_CSV = Path("/var/lib/battguard/history.csv")
USER_DIR = Path.home() / ".local" / "share" / "battguard"
USER_CSV = USER_DIR / "history.csv"
DEFAULT_OUT = USER_DIR / "battery-report.html"

CSV_FIELDS = [
    "timestamp",
    "event",
    "status",
    "ac_online",
    "capacity_pct",
    "energy_full_mwh",
    "energy_design_mwh",
    "health_pct",
    "cycle_count",
    "power_mw",
    "voltage_mv",
]


def read_text(path: Path) -> str:
    try:
        return path.read_text(encoding="utf-8", errors="ignore").strip()
    except OSError:
        return ""


def read_float(path: Path):
    val = read_text(path)
    if not val:
        return None
    try:
        return float(val)
    except ValueError:
        return None


def short_home_path(path: Path) -> str:
    try:
        return "~/" + str(path.resolve().relative_to(Path.home().resolve()))
    except ValueError:
        return str(path)


def is_device_scope(ps: Path) -> bool:
    return read_text(ps / "scope") == "Device"


def find_battery(ps_root: Path = Path("/sys/class/power_supply")):
    if not ps_root.is_dir():
        return None
    for candidate in sorted(ps_root.iterdir()):
        if is_device_scope(candidate):
            continue
        if candidate.name.startswith("BAT") or candidate.name == "macsmc-battery":
            return candidate
    for candidate in sorted(ps_root.iterdir()):
        if is_device_scope(candidate):
            continue
        if read_text(candidate / "type") == "Battery":
            return candidate
    return None


def is_ac_online(bat_path, ps_root: Path = Path("/sys/class/power_supply")):
    if ps_root.is_dir():
        found_ac = False
        for ps in sorted(ps_root.iterdir()):
            if is_device_scope(ps):
                continue
            ptype = read_text(ps / "type")
            if ptype in ("Mains", "USB", "USB_PD"):
                online = read_text(ps / "online")
                if online in ("0", "1"):
                    found_ac = True
                    if online == "1":
                        return True
        if found_ac:
            return False
    if bat_path:
        return read_text(bat_path / "status") != "Discharging"
    return True


def read_charge_limit(bat_path, vendor_path: Path = Path("/sys/class/dmi/id/sys_vendor")):
    if not bat_path:
        return "N/A", "No battery sensor"
    for name in ("charge_control_end_threshold", "charge_stop_threshold"):
        val = read_text(bat_path / name)
        if val.isdigit():
            return f"{val}% Cap", "Kernel charge limit"
    for path in glob.glob("/sys/bus/platform/drivers/ideapad_acpi/*/conservation_mode"):
        if read_text(Path(path)) == "1":
            return "60% Cap", "Conservation mode"
    vendor = read_text(vendor_path)
    if "HP" in vendor or "Hewlett" in vendor:
        return "BIOS Managed", "HP firmware care"
    return "Uncapped", "Charging to 100%"


def read_cpu_boost():
    boost = read_text(Path("/sys/devices/system/cpu/cpufreq/boost"))
    if boost in ("0", "1"):
        return "Enabled" if boost == "1" else "Disabled"
    no_turbo = read_text(Path("/sys/devices/system/cpu/intel_pstate/no_turbo"))
    if no_turbo in ("0", "1"):
        return "Disabled" if no_turbo == "1" else "Enabled"
    return "Unknown"


def read_watcher_state(ac_online: int):
    try:
        res = subprocess.run(
            ["systemctl", "is-active", "battguard-watch.service"],
            capture_output=True,
            text=True,
            timeout=1.5,
        )
        state = res.stdout.strip()
    except (OSError, subprocess.SubprocessError):
        return "Unknown", "neutral"

    if state == "active":
        return "Armed · Watching games on battery", "good"
    if state == "inactive":
        if ac_online:
            return "Idle on AC · 0% CPU / RAM overhead", "good"
        return "Inactive on battery", "warn"
    return "Not installed via systemd", "neutral"


def read_live_snapshot(event="snapshot"):
    bat = find_battery()
    now_str = dt.datetime.now().strftime("%Y-%m-%d %H:%M:%S")
    host_vendor = read_text(Path("/sys/class/dmi/id/sys_vendor"))
    host_product = read_text(Path("/sys/class/dmi/id/product_name"))
    host_model = host_product or host_vendor or platform.node()
    if host_vendor and host_product and host_vendor.lower() not in host_product.lower():
        host_model = f"{host_vendor} {host_product}"

    os_pretty = ""
    os_release = Path("/etc/os-release")
    if os_release.is_file():
        for line in read_text(os_release).splitlines():
            if line.startswith("PRETTY_NAME="):
                os_pretty = line.split("=", 1)[1].strip().strip('"')
                break
    os_info = f"{os_pretty or platform.system()} · Kernel {platform.release()}"

    if not bat:
        limit_val, limit_sub = read_charge_limit(None)
        watch_txt, watch_tone = read_watcher_state(1)
        return {
            "timestamp": now_str,
            "event": event,
            "status": "No Battery",
            "ac_online": 1,
            "capacity_pct": None,
            "energy_full_mwh": None,
            "energy_design_mwh": None,
            "health_pct": None,
            "cycle_count": None,
            "power_mw": None,
            "voltage_mv": None,
            "meta": {
                "device": "N/A",
                "manufacturer": "—",
                "model": "—",
                "technology": "—",
                "charge_limit": limit_val,
                "charge_limit_sub": limit_sub,
                "cpu_boost": read_cpu_boost(),
                "watcher_text": watch_txt,
                "watcher_tone": watch_tone,
                "host_model": host_model,
                "os_info": os_info,
            },
        }

    status = read_text(bat / "status") or "Unknown"
    ac = 1 if is_ac_online(bat) else 0
    cap_pct = read_float(bat / "capacity")

    voltage_uv = read_float(bat / "voltage_now") or read_float(bat / "voltage_min_design")
    voltage_mv = round(voltage_uv / 1000.0, 1) if voltage_uv else None

    e_full_uwh = read_float(bat / "energy_full")
    e_design_uwh = read_float(bat / "energy_full_design")
    if e_full_uwh or e_design_uwh:
        full_mwh = round(e_full_uwh / 1000.0, 1) if e_full_uwh else None
        design_mwh = round(e_design_uwh / 1000.0, 1) if e_design_uwh else None
    else:
        c_full_uah = read_float(bat / "charge_full")
        c_design_uah = read_float(bat / "charge_full_design")
        v_ref = read_float(bat / "voltage_min_design") or voltage_uv or 11550000.0
        full_mwh = round((c_full_uah * v_ref) / 1e9, 1) if c_full_uah else None
        design_mwh = round((c_design_uah * v_ref) / 1e9, 1) if c_design_uah else None

    if cap_pct is None:
        e_now = read_float(bat / "energy_now")
        if e_now is not None and e_full_uwh and e_full_uwh > 0:
            cap_pct = max(0.0, min(100.0, (e_now / e_full_uwh) * 100.0))
        else:
            c_now = read_float(bat / "charge_now")
            c_full = read_float(bat / "charge_full")
            if c_now is not None and c_full and c_full > 0:
                cap_pct = max(0.0, min(100.0, (c_now / c_full) * 100.0))

    health_pct = None
    if full_mwh and design_mwh and design_mwh > 0:
        health_pct = round((full_mwh / design_mwh) * 100.0, 2)

    power_uw = read_float(bat / "power_now")
    if power_uw is not None:
        power_mw = round(abs(power_uw) / 1000.0, 1)
    else:
        curr_ua = read_float(bat / "current_now")
        if curr_ua is not None and voltage_uv:
            power_mw = round(abs(curr_ua * voltage_uv) / 1e9, 1)
        else:
            power_mw = None

    cyc_raw = read_text(bat / "cycle_count")
    cycle_count = int(cyc_raw) if cyc_raw.isdigit() and int(cyc_raw) > 0 else None

    limit_val, limit_sub = read_charge_limit(bat)
    watch_txt, watch_tone = read_watcher_state(ac)

    return {
        "timestamp": now_str,
        "event": event,
        "status": status,
        "ac_online": ac,
        "capacity_pct": round(cap_pct, 1) if cap_pct is not None else None,
        "energy_full_mwh": full_mwh,
        "energy_design_mwh": design_mwh,
        "health_pct": health_pct,
        "cycle_count": cycle_count,
        "power_mw": power_mw,
        "voltage_mv": voltage_mv,
        "meta": {
            "device": bat.name,
            "manufacturer": read_text(bat / "manufacturer") or "—",
            "model": read_text(bat / "model_name") or "—",
            "technology": read_text(bat / "technology") or "—",
            "charge_limit": limit_val,
            "charge_limit_sub": limit_sub,
            "cpu_boost": read_cpu_boost(),
            "watcher_text": watch_txt,
            "watcher_tone": watch_tone,
            "host_model": host_model,
            "os_info": os_info,
        },
    }


def append_csv(path: Path, snap: dict):
    path.parent.mkdir(parents=True, exist_ok=True)
    row = {k: ("" if snap.get(k) is None else snap.get(k)) for k in CSV_FIELDS}
    with path.open("a+", newline="", encoding="utf-8") as fh:
        if fcntl is not None:
            fcntl.flock(fh, fcntl.LOCK_EX)
        try:
            fh.seek(0, os.SEEK_END)
            new_file = fh.tell() == 0
            writer = csv.DictWriter(fh, fieldnames=CSV_FIELDS)
            if new_file:
                writer.writeheader()
            writer.writerow(row)
            fh.flush()
        finally:
            if fcntl is not None:
                fcntl.flock(fh, fcntl.LOCK_UN)
    try:
        os.chmod(path, 0o644)
    except OSError:
        pass


def parse_opt_float(val):
    try:
        return float(val) if val not in (None, "") else None
    except ValueError:
        return None


def parse_opt_int(val):
    try:
        return int(float(val)) if val not in (None, "") else None
    except ValueError:
        return None


def load_history():
    merged = {}
    for p in (SYSTEM_CSV, USER_CSV):
        if not p.is_file():
            continue
        try:
            with p.open("r", newline="", encoding="utf-8") as fh:
                for raw in csv.DictReader(fh):
                    ts = (raw.get("timestamp") or "").strip()
                    if not ts:
                        continue
                    try:
                        parsed_dt = dt.datetime.strptime(ts, "%Y-%m-%d %H:%M:%S")
                    except ValueError:
                        continue
                    merged[ts] = {
                        "dt": parsed_dt,
                        "timestamp": ts,
                        "event": (raw.get("event") or "snapshot").strip(),
                        "status": (raw.get("status") or "Unknown").strip(),
                        "ac_online": parse_opt_int(raw.get("ac_online")),
                        "capacity_pct": parse_opt_float(raw.get("capacity_pct")),
                        "energy_full_mwh": parse_opt_float(raw.get("energy_full_mwh")),
                        "energy_design_mwh": parse_opt_float(raw.get("energy_design_mwh")),
                        "health_pct": parse_opt_float(raw.get("health_pct")),
                        "cycle_count": parse_opt_int(raw.get("cycle_count")),
                        "power_mw": parse_opt_float(raw.get("power_mw")),
                        "voltage_mv": parse_opt_float(raw.get("voltage_mv")),
                    }
        except (OSError, csv.Error, UnicodeDecodeError):
            continue
    return sorted(merged.values(), key=lambda r: r["dt"])


def load_upower_recent(hours=168):
    cutoff = dt.datetime.now().timestamp() - (hours * 3600)
    upower_dir = Path("/var/lib/upower")
    if not upower_dir.is_dir():
        return []
    skip_tokens = ("hidpp", "mouse", "keyboard", "headset", "gamepad", "phone", "tablet")
    all_files = sorted(upower_dir.glob("history-charge-*.dat"), key=lambda f: f.stat().st_mtime, reverse=True)
    files = [f for f in all_files if not any(tok in f.name.lower() for tok in skip_tokens)]
    for fpath in files:
        pts = []
        try:
            for line in fpath.read_text(encoding="utf-8", errors="ignore").splitlines():
                parts = line.split("\t")
                if len(parts) < 3:
                    continue
                try:
                    ts = float(parts[0])
                    val = float(parts[1])
                    d_obj = dt.datetime.fromtimestamp(ts)
                except (ValueError, OverflowError, OSError):
                    continue
                if ts < cutoff or not (0.0 <= val <= 100.0):
                    continue
                pts.append((d_obj, val, parts[2].strip().lower()))
        except OSError:
            continue
        if len(pts) >= 2:
            pts.sort(key=lambda x: x[0])
            if len(pts) > 180:
                last_idx = len(pts) - 1
                pts = [pts[min(last_idx, round(i * last_idx / 179.0))] for i in range(180)]
            return pts
    return []


def compute_monthly(rows):
    buckets = {}
    for r in rows:
        ym = r["dt"].strftime("%Y-%m")
        buckets.setdefault(ym, []).append(r)

    summary = []
    prev_health = None
    for ym in sorted(buckets.keys()):
        items = buckets[ym]
        healths = [x["health_pct"] for x in items if x["health_pct"] is not None]
        fulls = [x["energy_full_mwh"] for x in items if x["energy_full_mwh"] is not None]
        batt_events = sum(1 for x in items if x["ac_online"] == 0)
        ac_events = sum(1 for x in items if x["ac_online"] == 1)
        dis_watts = [
            x["power_mw"] / 1000.0
            for x in items
            if x["ac_online"] == 0 and x["power_mw"] is not None and x["power_mw"] > 500
        ]
        avg_h = round(sum(healths) / len(healths), 1) if healths else None
        delta_h = round(avg_h - prev_health, 1) if (avg_h is not None and prev_health is not None) else None
        if delta_h is not None and abs(delta_h) < 0.05:
            delta_h = 0.0
        if avg_h is not None:
            prev_health = avg_h
        summary.append(
            {
                "month": ym,
                "samples": len(items),
                "avg_health": avg_h,
                "min_wh": round(min(fulls) / 1000.0, 1) if fulls else None,
                "max_wh": round(max(fulls) / 1000.0, 1) if fulls else None,
                "delta_health": delta_h,
                "batt_events": batt_events,
                "ac_events": ac_events,
                "avg_discharge_w": round(sum(dis_watts) / len(dis_watts), 1) if dis_watts else None,
            }
        )
    return summary


def detect_degradation_events(rows):
    by_day = {}
    for r in rows:
        if r["health_pct"] is None or r["energy_full_mwh"] is None:
            continue
        day = r["dt"].strftime("%Y-%m-%d")
        by_day.setdefault(day, []).append(r)

    daily = []
    for day in sorted(by_day.keys()):
        items = by_day[day]
        avg_h = sum(x["health_pct"] for x in items) / len(items)
        avg_wh = sum(x["energy_full_mwh"] for x in items) / len(items) / 1000.0
        unplugs = sum(1 for x in items if x["event"] == "ac-unplug" or x["ac_online"] == 0)
        daily.append((day, avg_h, avg_wh, unplugs))

    drops = []
    for i in range(1, len(daily)):
        prev_day, prev_h, prev_wh, _ = daily[i - 1]
        cur_day, cur_h, cur_wh, unplugs = daily[i]
        diff_h = cur_h - prev_h
        if diff_h <= -0.5:
            drops.append(
                {
                    "date": cur_day,
                    "from_h": round(prev_h, 1),
                    "to_h": round(cur_h, 1),
                    "delta_h": round(diff_h, 1),
                    "delta_wh": round(cur_wh - prev_wh, 1),
                    "note": f"{unplugs} battery session(s) logged" if unplugs else "Recalibration or thermal wear",
                }
            )
    return daily, list(reversed(drops))


def compute_forecast(daily):
    caveat = "Note: BMS recalibration and ambient temperature can shift readings by 2–5%."
    if len(daily) < 2:
        return (
            "Baseline captured today. Plug/unplug events and daily checks will build your degradation curve automatically. "
            + caveat
        )
    d0 = dt.datetime.strptime(daily[0][0], "%Y-%m-%d")
    xs = [(dt.datetime.strptime(d[0], "%Y-%m-%d") - d0).days for d in daily]
    ys = [d[1] for d in daily]
    span = xs[-1] - xs[0]
    if span < 30:
        return (
            f"Tracking active since {daily[0][0]} ({span} day(s) span, {len(daily)} logged). "
            f"Linear wear projection unlocks after 30+ days of data. {caveat}"
        )
    n = len(xs)
    mx = sum(xs) / n
    my = sum(ys) / n
    denom = sum((x - mx) ** 2 for x in xs)
    if denom == 0:
        return f"Full-charge capacity has remained steady across {span} recorded days. {caveat}"
    slope_per_day = sum((x - mx) * (y - my) for x, y in zip(xs, ys)) / denom
    per_month = slope_per_day * 30.0
    cur_h = ys[-1]
    if slope_per_day >= -0.002:
        return f"Stable ({per_month:+.1f}% / month over {span} days). No measurable wear trend. {caveat}"
    if cur_h <= 70.0:
        return f"Losing ~{abs(per_month):.1f}% / month over {span} days; already below the 70% replacement threshold. {caveat}"
    months_to_70 = (cur_h - 70.0) / abs(per_month)
    return (
        f"Degrading ~{abs(per_month):.1f}% / month over {span} days — projected to hit 70% in ~{months_to_70:.1f} months. "
        + caveat
    )


def nice_axis_scale(max_val: float):
    if max_val <= 0:
        max_val = 10.0
    for step in (5, 10, 20, 25, 50, 100):
        top = math.ceil(max_val / step) * step
        ticks = int(top / step)
        if 3 <= ticks <= 5:
            return float(top), [step * i for i in range(ticks + 1)]
    top = math.ceil(max_val / 25.0) * 25.0
    return float(top), [0, top * 0.25, top * 0.5, top * 0.75, top]


def svg_capacity_chart(daily, design_mwh):
    w, h = 760, 210
    pad_l, pad_r, pad_t, pad_b = 54, 18, 22, 32
    cw, ch = w - pad_l - pad_r, h - pad_t - pad_b
    design_wh = (design_mwh / 1000.0) if design_mwh else None

    if not daily:
        return '<div class="empty-note">No capacity telemetry recorded yet.</div>'

    wh_vals = [d[2] for d in daily]
    peak = max(wh_vals + ([design_wh] if design_wh else [10.0]))
    y_max, ticks = nice_axis_scale(peak)

    def y_pos(val):
        return pad_t + ch - (val / y_max) * ch

    grid_lines = []
    for v in ticks:
        yp = y_pos(v)
        grid_lines.append(
            f'<line x1="{pad_l}" y1="{yp:.1f}" x2="{w - pad_r}" y2="{yp:.1f}" class="grid-line" />'
            f'<text x="{pad_l - 8}" y="{yp + 4:.1f}" text-anchor="end" class="axis-label">{v:.0f} Wh</text>'
        )

    design_svg = ""
    if design_wh:
        yd = y_pos(design_wh)
        label_y = yd + 13.0 if yd < pad_t + 14.0 else yd - 5.0
        design_svg = (
            f'<line x1="{pad_l}" y1="{yd:.1f}" x2="{w - pad_r}" y2="{yd:.1f}" class="design-line" />'
            f'<text x="{w - pad_r}" y="{label_y:.1f}" text-anchor="end" class="design-label">Design {design_wh:.1f} Wh</text>'
        )

    coords = []
    n = len(daily)
    for i, (day, health, wh, _) in enumerate(daily):
        xp = pad_l + (cw / 2.0) if n == 1 else pad_l + (i / (n - 1)) * cw
        yp = y_pos(wh)
        coords.append((xp, yp, day, health, wh))

    if n == 1:
        xp, yp, day, health, wh = coords[0]
        tip = html.escape(f"{day} · {wh:.1f} Wh ({health:.1f}% health)", quote=True)
        path_svg = (
            f'<line x1="{pad_l}" y1="{yp:.1f}" x2="{w - pad_r}" y2="{yp:.1f}" class="series-line-muted" />'
            f'<circle cx="{xp:.1f}" cy="{yp:.1f}" r="5" class="series-dot" tabindex="0" data-target="cap-readout" '
            f'data-tip="{tip}" />'
            f'<text x="{xp:.1f}" y="{h - 8}" text-anchor="middle" class="axis-label">{html.escape(day)}</text>'
        )
    else:
        pts_str = " ".join(f"{x:.1f},{y:.1f}" for x, y, _, _, _ in coords)
        area_str = f"{coords[0][0]:.1f},{pad_t + ch:.1f} {pts_str} {coords[-1][0]:.1f},{pad_t + ch:.1f}"
        dots = []
        for x, y, day, health, wh in coords:
            tip = html.escape(f"{day} · {wh:.1f} Wh ({health:.1f}% health)", quote=True)
            dots.append(
                f'<circle cx="{x:.1f}" cy="{y:.1f}" r="3.5" class="series-dot" tabindex="0" data-target="cap-readout" '
                f'data-tip="{tip}" />'
            )
        label_idxs = sorted({0, n // 2, n - 1})
        xlabels = []
        for idx in label_idxs:
            anchor = "start" if idx == 0 else ("end" if idx == n - 1 else "middle")
            xlabels.append(
                f'<text x="{coords[idx][0]:.1f}" y="{h - 8}" text-anchor="{anchor}" class="axis-label">{html.escape(coords[idx][2])}</text>'
            )
        path_svg = (
            f'<polygon points="{area_str}" class="series-area" />'
            f'<polyline points="{pts_str}" class="series-line" />'
            + "".join(dots)
            + "".join(xlabels)
        )

    return (
        f'<svg viewBox="0 0 {w} {h}" class="chart-svg" role="img" aria-label="Full charge capacity history">'
        + "".join(grid_lines)
        + design_svg
        + path_svg
        + "</svg>"
    )


def svg_recent_chart(upower_pts, rows):
    w, h = 760, 175
    pad_l, pad_r, pad_t, pad_b = 46, 18, 14, 30
    cw, ch = w - pad_l - pad_r, h - pad_t - pad_b

    series = upower_pts
    source_label = "UPower 7-day telemetry · shaded = battery"
    if len(series) < 2:
        series = [
            (r["dt"], r["capacity_pct"], "discharging" if r["ac_online"] == 0 else "charging")
            for r in rows[-120:]
            if r["capacity_pct"] is not None
        ]
        source_label = "BattGuard event log · shaded = battery"

    if len(series) < 2:
        return (
            '<div class="empty-note">Waiting for at least two power events — unplug and replug once to plot your charge curve.</div>',
            "BattGuard event log",
        )

    t0 = series[0][0].timestamp()
    t1 = series[-1][0].timestamp()
    tspan = max(t1 - t0, 1.0)

    def x_pos(d):
        return pad_l + ((d.timestamp() - t0) / tspan) * cw

    def y_pos(pct):
        return pad_t + ch - (max(0.0, min(100.0, pct)) / 100.0) * ch

    grid = []
    for pct in (0, 25, 50, 75, 100):
        yp = y_pos(pct)
        grid.append(
            f'<line x1="{pad_l}" y1="{yp:.1f}" x2="{w - pad_r}" y2="{yp:.1f}" class="grid-line" />'
            f'<text x="{pad_l - 8}" y="{yp + 4:.1f}" text-anchor="end" class="axis-label">{pct}%</text>'
        )

    bands = []
    for i in range(len(series) - 1):
        d_a, _, st_a = series[i]
        d_b, _, _ = series[i + 1]
        if "discharg" in st_a:
            xa, xb = x_pos(d_a), x_pos(d_b)
            if xb > xa:
                bands.append(
                    f'<rect x="{xa:.1f}" y="{pad_t}" width="{xb - xa:.1f}" height="{ch}" class="discharge-band" />'
                )

    pts_str = " ".join(f"{x_pos(d):.1f},{y_pos(v):.1f}" for d, v, _ in series)
    step = max(1, len(series) // 45)
    dots = []
    for d, v, st in series[::step]:
        tip_date = d.strftime("%b %d %H:%M")
        tip = html.escape(f"{tip_date} · {v:.0f}% ({st})", quote=True)
        dots.append(
            f'<circle cx="{x_pos(d):.1f}" cy="{y_pos(v):.1f}" r="3.2" class="series-dot-thin" tabindex="0" data-target="rec-readout" '
            f'data-tip="{tip}" />'
        )

    t_start = series[0][0].strftime("%b %d %H:%M")
    t_mid = series[len(series) // 2][0].strftime("%b %d %H:%M")
    t_end = series[-1][0].strftime("%b %d %H:%M")
    xlabels = [
        f'<text x="{pad_l}" y="{h - 8}" text-anchor="start" class="axis-label">{t_start}</text>',
    ]
    if len(series) >= 3 and t_mid not in (t_start, t_end):
        xlabels.append(f'<text x="{pad_l + cw / 2:.1f}" y="{h - 8}" text-anchor="middle" class="axis-label">{t_mid}</text>')
    xlabels.append(f'<text x="{w - pad_r}" y="{h - 8}" text-anchor="end" class="axis-label">{t_end}</text>')

    svg = (
        f'<svg viewBox="0 0 {w} {h}" class="chart-svg" role="img" aria-label="Recent battery charge percentage">'
        + "".join(bands)
        + "".join(grid)
        + f'<polyline points="{pts_str}" class="series-line" />'
        + "".join(dots)
        + "".join(xlabels)
        + "</svg>"
    )
    return svg, source_label


def build_capacity_bar(full_wh, design_wh, health_pct, tone):
    if not (full_wh and design_wh and health_pct is not None):
        return ""
    clamped = max(0.0, min(100.0, health_pct))
    lost_wh = max(0.0, design_wh - full_wh)
    return (
        '<div class="cap-meter">'
        '  <div class="cap-meter-head mono">'
        f'    <span>Usable capacity: <strong>{full_wh:.1f} Wh</strong> ({clamped:.1f}%)</span>'
        f'    <span>Wear loss: {lost_wh:.1f} Wh · Design: {design_wh:.1f} Wh</span>'
        '  </div>'
        '  <div class="cap-track">'
        f'    <div class="cap-fill tone-bg-{tone}" style="width:{clamped:.1f}%"></div>'
        '    <div class="cap-threshold" title="70% recommended service threshold"></div>'
        '  </div>'
        '  <div class="cap-meter-foot mono">'
        '    <span>0%</span>'
        '    <span class="cap-70-label">70% service line</span>'
        '    <span>100%</span>'
        '  </div>'
        '</div>'
    )


def format_hm(hours: float):
    total_mins = max(0, int(round(hours * 60.0)))
    return divmod(total_mins, 60)


def estimate_runtime_text(snap, full_wh):
    if not full_wh:
        return "Runtime estimate unavailable"
    cap_pct = snap["capacity_pct"] if snap["capacity_pct"] is not None else 100.0
    rem_wh = full_wh * (cap_pct / 100.0)
    if snap["ac_online"] == 0 and snap["power_mw"] and snap["power_mw"] > 1000:
        h_i, m_i = format_hm(rem_wh / (snap["power_mw"] / 1000.0))
        return f"~{h_i}h {m_i:02d}m remaining at {snap['power_mw']/1000.0:.1f} W"
    h_i, m_i = format_hm(full_wh / 12.0)
    return f"~{h_i}h {m_i:02d}m est. full charge @ 12 W light load"


def health_tone(health):
    if health is None:
        return "neutral", "Unknown"
    if health >= 85.0:
        return "good", "Healthy"
    if health >= 70.0:
        return "warn", "Moderate Wear"
    return "bad", "Service Soon"


def fmt_num(val, suffix="", decimals=1):
    if val is None:
        return "—"
    return f"{val:.{decimals}f}{suffix}"


def build_monthly_table(monthly):
    if not monthly:
        return '<div class="empty-note">No monthly data logged yet.</div>'
    rows_html = []
    for m in reversed(monthly):
        delta = "—"
        if m["delta_health"] is not None:
            cls = "tone-bad" if m["delta_health"] < -0.5 else ("tone-good" if m["delta_health"] > 0 else "")
            delta = f'<span class="{cls}">{m["delta_health"]:+.1f}%</span>'
        cap_rng = "—"
        if m["min_wh"] is not None and m["max_wh"] is not None:
            cap_rng = f'{m["min_wh"]:.1f} – {m["max_wh"]:.1f} Wh' if m["min_wh"] != m["max_wh"] else f'{m["max_wh"]:.1f} Wh'
        rows_html.append(
            "<tr>"
            f'<td class="mono">{m["month"]}</td>'
            f'<td class="num mono">{fmt_num(m["avg_health"], "%", 1)}</td>'
            f'<td class="num mono">{delta}</td>'
            f'<td class="num mono">{cap_rng}</td>'
            f'<td class="num mono">{m["batt_events"]} batt / {m["ac_events"]} AC</td>'
            f'<td class="num mono">{fmt_num(m["avg_discharge_w"], " W", 1)}</td>'
            "</tr>"
        )
    return (
        '<div class="table-wrap"><table><thead><tr>'
        "<th>Month</th><th class='num'>Avg Health</th><th class='num'>MoM Change</th>"
        "<th class='num'>Full Capacity</th><th class='num'>Logged States</th><th class='num'>Avg Battery Draw</th>"
        "</tr></thead><tbody>"
        + "".join(rows_html)
        + "</tbody></table></div>"
    )


def build_drops_table(drops):
    if not drops:
        return '<div class="empty-note">No sudden capacity drops (&ge; 0.5% day-over-day) detected in recorded history.</div>'
    rows_html = []
    for d in drops[:12]:
        rows_html.append(
            "<tr>"
            f'<td class="mono">{d["date"]}</td>'
            f'<td class="num mono">{d["from_h"]:.1f}% &rarr; {d["to_h"]:.1f}%</td>'
            f'<td class="num mono tone-bad">{d["delta_h"]:+.1f}% ({d["delta_wh"]:+.1f} Wh)</td>'
            f'<td>{html.escape(d["note"])}</td>'
            "</tr>"
        )
    return (
        '<div class="table-wrap"><table><thead><tr>'
        "<th>Date</th><th class='num'>Health Shift</th><th class='num'>Loss</th><th>Context</th>"
        "</tr></thead><tbody>"
        + "".join(rows_html)
        + "</tbody></table></div>"
    )


def build_events_table(rows):
    if not rows:
        return ""
    rows_html = []
    for r in reversed(rows[-15:]):
        pwr = "AC" if r["ac_online"] == 1 else "Battery"
        draw = fmt_num(r["power_mw"] / 1000.0, " W", 1) if r["power_mw"] else "—"
        rows_html.append(
            "<tr>"
            f'<td class="mono">{r["timestamp"]}</td>'
            f'<td><span class="tag mono">{html.escape(r["event"])}</span></td>'
            f'<td class="mono">{pwr} ({html.escape(r["status"])})</td>'
            f'<td class="num mono">{fmt_num(r["capacity_pct"], "%", 0)}</td>'
            f'<td class="num mono">{fmt_num(r["health_pct"], "%", 1)}</td>'
            f'<td class="num mono">{draw}</td>'
            "</tr>"
        )
    return (
        '<div class="table-wrap"><table><thead><tr>'
        "<th>Timestamp</th><th>Event</th><th>Power</th>"
        "<th class='num'>Charge</th><th class='num'>Health</th><th class='num'>Draw</th>"
        "</tr></thead><tbody>"
        + "".join(rows_html)
        + "</tbody></table></div>"
    )


HTML_TEMPLATE = """<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="UTF-8">
<meta name="viewport" content="width=device-width, initial-scale=1.0">
<title>BattGuard — Battery Diagnostic Report</title>
<style>
  :root {
    --bg: #f6f6f3;
    --surface: #ffffff;
    --ink: #141413;
    --muted: #61615c;
    --line: #e2e2dc;
    --line-strong: #c8c8c0;
    --good: #1f6f43;
    --warn: #9a6700;
    --bad: #b42318;
    --series: #1d4ed8;
    --series-fill: rgba(29, 78, 216, 0.08);
    --discharge: rgba(154, 103, 0, 0.09);
  }
  [data-theme="dark"] {
    --bg: #111210;
    --surface: #171816;
    --ink: #ebebea;
    --muted: #93948e;
    --line: #282a26;
    --line-strong: #3c3f39;
    --good: #4ead77;
    --warn: #d8a234;
    --bad: #e35d52;
    --series: #60a5fa;
    --series-fill: rgba(96, 165, 250, 0.11);
    --discharge: rgba(216, 162, 52, 0.12);
  }
  * { box-sizing: border-box; }
  body {
    margin: 0;
    background: var(--bg);
    color: var(--ink);
    font-family: -apple-system, BlinkMacSystemFont, "Inter", "Segoe UI", Roboto, sans-serif;
    font-size: 15px;
    line-height: 1.5;
    -webkit-font-smoothing: antialiased;
  }
  .mono {
    font-family: ui-monospace, "JetBrains Mono", "Cascadia Mono", "SFMono-Regular", Menlo, Consolas, monospace;
    font-variant-numeric: tabular-nums;
  }
  .sheet {
    max-width: 1080px;
    margin: 28px auto 64px;
    background: var(--surface);
    border: 1px solid var(--line);
  }
  .masthead {
    display: flex;
    justify-content: space-between;
    align-items: flex-start;
    flex-wrap: wrap;
    gap: 16px;
    padding: 26px 32px 20px;
    border-bottom: 1px solid var(--line);
  }
  .eyebrow {
    font-size: 13px;
    letter-spacing: 0.12em;
    text-transform: uppercase;
    color: var(--muted);
    margin-bottom: 6px;
  }
  h1 {
    margin: 0;
    font-size: 22px;
    font-weight: 600;
    letter-spacing: -0.02em;
  }
  .submeta {
    margin-top: 6px;
    color: var(--muted);
    font-size: 13px;
  }
  .actions {
    display: flex;
    gap: 8px;
    flex-shrink: 0;
  }
  button.ctrl {
    background: transparent;
    color: var(--ink);
    border: 1px solid var(--line-strong);
    padding: 6px 12px;
    font-size: 13px;
    font-family: inherit;
    cursor: pointer;
  }
  button.ctrl:hover { border-color: var(--ink); }
  button.ctrl:focus-visible, [data-tip]:focus-visible { outline: 2px solid var(--series); outline-offset: 2px; }
  .status-strip {
    display: flex;
    justify-content: space-between;
    align-items: center;
    flex-wrap: wrap;
    gap: 10px 24px;
    padding: 10px 32px;
    border-bottom: 1px solid var(--line);
    background: var(--bg);
    font-size: 13px;
    color: var(--muted);
  }
  .status-dot {
    display: inline-block;
    width: 7px;
    height: 7px;
    border-radius: 50%;
    margin-right: 7px;
    vertical-align: middle;
    background: var(--muted);
  }
  .dot-good { background: var(--good); }
  .dot-warn { background: var(--warn); }
  .kpis {
    display: grid;
    grid-template-columns: repeat(4, 1fr);
    border-bottom: 1px solid var(--line);
  }
  .kpi {
    padding: 20px 24px;
    border-right: 1px solid var(--line);
  }
  .kpi:last-child { border-right: none; }
  .kpi-label {
    font-size: 13px;
    text-transform: uppercase;
    letter-spacing: 0.08em;
    color: var(--muted);
    margin-bottom: 8px;
  }
  .kpi-value {
    font-size: 26px;
    font-weight: 600;
    letter-spacing: -0.02em;
    line-height: 1.15;
    white-space: nowrap;
  }
  .kpi-value.compact { font-size: 20px; padding-top: 4px; }
  .kpi-sub {
    margin-top: 6px;
    font-size: 13px;
    color: var(--muted);
    white-space: nowrap;
    overflow: hidden;
    text-overflow: ellipsis;
  }
  .tone-good { color: var(--good); }
  .tone-warn { color: var(--warn); }
  .tone-bad { color: var(--bad); }
  .tone-bg-good { background: var(--good); }
  .tone-bg-warn { background: var(--warn); }
  .tone-bg-bad { background: var(--bad); }
  .tone-bg-neutral { background: var(--series); }
  section {
    padding: 22px 32px;
    border-bottom: 1px solid var(--line);
  }
  section:last-of-type { border-bottom: none; }
  .sec-head {
    display: flex;
    justify-content: space-between;
    align-items: baseline;
    flex-wrap: wrap;
    gap: 6px 12px;
    margin-bottom: 14px;
  }
  h2 {
    margin: 0;
    font-size: 13px;
    font-weight: 600;
    text-transform: uppercase;
    letter-spacing: 0.08em;
  }
  .sec-note { font-size: 13px; color: var(--muted); }
  .cap-meter { margin-bottom: 18px; }
  .cap-meter-head, .cap-meter-foot {
    display: flex;
    justify-content: space-between;
    flex-wrap: wrap;
    gap: 4px 12px;
    font-size: 13px;
    color: var(--muted);
  }
  .cap-meter-head strong { color: var(--ink); font-weight: 600; }
  .cap-track {
    position: relative;
    height: 10px;
    background: var(--bg);
    border: 1px solid var(--line-strong);
    margin: 7px 0 5px;
  }
  .cap-fill { height: 100%; }
  .cap-threshold {
    position: absolute;
    left: 70%;
    top: -3px;
    bottom: -3px;
    width: 1px;
    background: var(--ink);
    opacity: 0.55;
  }
  .cap-meter-foot { position: relative; font-size: 13px; }
  .cap-70-label { position: absolute; left: 70%; transform: translateX(-50%); white-space: nowrap; }
  .forecast-bar {
    padding: 9px 14px;
    border-left: 2px solid var(--series);
    background: var(--bg);
    font-size: 14px;
    margin-bottom: 14px;
  }
  .chart-wrap { position: relative; width: 100%; }
  .chart-svg { width: 100%; height: auto; display: block; }
  .grid-line { stroke: var(--line); stroke-width: 1; }
  .axis-label { fill: var(--muted); font-size: 12px; font-family: ui-monospace, monospace; }
  .design-line { stroke: var(--muted); stroke-width: 1; stroke-dasharray: 4 4; }
  .design-label { fill: var(--muted); font-size: 12px; font-family: ui-monospace, monospace; }
  .series-line { fill: none; stroke: var(--series); stroke-width: 2; stroke-linejoin: round; }
  .series-line-muted { stroke: var(--series); stroke-width: 1.5; stroke-dasharray: 3 3; opacity: 0.5; }
  .series-area { fill: var(--series-fill); }
  .series-dot { fill: var(--surface); stroke: var(--series); stroke-width: 2; cursor: pointer; }
  .series-dot-thin { fill: var(--series); opacity: 0.85; cursor: pointer; }
  .discharge-band { fill: var(--discharge); }
  .empty-note {
    padding: 10px 14px;
    border-left: 2px solid var(--line-strong);
    background: var(--bg);
    color: var(--muted);
    font-size: 14px;
  }
  .tooltip {
    position: fixed;
    pointer-events: none;
    background: var(--ink);
    color: var(--surface);
    padding: 5px 9px;
    font-size: 13px;
    display: none;
    z-index: 99;
  }
  .spec-grid {
    display: grid;
    grid-template-columns: repeat(3, 1fr);
    gap: 8px 24px;
  }
  .spec-item {
    display: flex;
    justify-content: space-between;
    gap: 12px;
    padding: 6px 0;
    border-bottom: 1px solid var(--line);
    font-size: 14px;
  }
  .spec-item span:last-child { text-align: right; word-break: break-word; }
  .spec-k { color: var(--muted); }
  .table-wrap { width: 100%; overflow-x: auto; -webkit-overflow-scrolling: touch; }
  table { width: 100%; border-collapse: collapse; font-size: 14px; }
  th {
    text-align: left;
    font-size: 13px;
    font-weight: 600;
    text-transform: uppercase;
    letter-spacing: 0.06em;
    color: var(--muted);
    padding: 8px 10px 8px 0;
    border-bottom: 1px solid var(--line-strong);
  }
  td {
    padding: 9px 10px 9px 0;
    border-bottom: 1px solid var(--line);
  }
  th.num, td.num { text-align: right; }
  .tag {
    display: inline-block;
    padding: 1px 6px;
    border: 1px solid var(--line-strong);
    font-size: 13px;
    color: var(--muted);
  }
  .foot {
    padding: 15px 32px;
    border-top: 1px solid var(--line);
    display: flex;
    justify-content: space-between;
    flex-wrap: wrap;
    gap: 8px 16px;
    font-size: 13px;
    color: var(--muted);
  }
  @media (max-width: 760px) {
    .sheet { margin: 0; border: none; }
    .masthead, .status-strip, section, .foot { padding-left: 18px; padding-right: 18px; }
    .kpis { grid-template-columns: repeat(2, 1fr); }
    .kpi { min-width: 0; padding: 16px; border-bottom: 1px solid var(--line); }
    .kpi:nth-child(2n) { border-right: none; }
    .kpi:nth-last-child(-n+2) { border-bottom: none; }
    .kpi-value { font-size: 22px; white-space: normal; overflow-wrap: anywhere; }
    .kpi-value.compact { font-size: 17px; }
    .spec-grid { grid-template-columns: 1fr; }
  }
  @media print {
    :root, [data-theme="dark"] {
      --bg: #ffffff;
      --surface: #ffffff;
      --ink: #141413;
      --muted: #52524e;
      --line: #d4d4ce;
      --line-strong: #b0b0a8;
      --good: #1f6f43;
      --warn: #855800;
      --bad: #b42318;
      --series: #1d4ed8;
      --series-fill: rgba(29, 78, 216, 0.08);
      --discharge: rgba(154, 103, 0, 0.09);
    }
    body { background: #fff; color: #141413; }
    .sheet { margin: 0; border: none; max-width: none; }
    .actions, .tooltip { display: none !important; }
    section, .kpis, .cap-meter, .forecast-bar, .chart-wrap, tr { break-inside: avoid; page-break-inside: avoid; }
    thead { display: table-header-group; }
    .cap-fill, .discharge-band { print-color-adjust: exact; -webkit-print-color-adjust: exact; }
  }
</style>
</head>
<body>
<div class="tooltip mono" id="tip"></div>
<main class="sheet">
  <header class="masthead">
    <div>
      <div class="eyebrow mono">BattGuard / Hardware Battery Ledger</div>
      <h1>__HOST_MODEL__</h1>
      <div class="submeta mono">__OS_INFO__ &middot; Device __DEVICE__ &middot; Generated __GENERATED__</div>
    </div>
    <div class="actions">
      <button class="ctrl" id="themeBtn" type="button">Dark mode</button>
      <button class="ctrl" onclick="window.print()" type="button">Print / PDF</button>
    </div>
  </header>

  <div class="status-strip mono">
    <span><span class="status-dot dot-__WATCHER_TONE__"></span>Game Guard: __WATCHER_TEXT__</span>
    <span>__RUNTIME_EST__</span>
  </div>

  <div class="kpis">
    <div class="kpi">
      <div class="kpi-label">Battery Health</div>
      <div class="kpi-value mono tone-__HEALTH_TONE__">__HEALTH_VAL__</div>
      <div class="kpi-sub mono">__HEALTH_TAG__ &middot; __FULL_DESIGN_WH__</div>
    </div>
    <div class="kpi">
      <div class="kpi-label">Current Charge</div>
      <div class="kpi-value mono">__CHARGE_VAL__</div>
      <div class="kpi-sub mono">__POWER_STATE__</div>
    </div>
    <div class="kpi">
      <div class="kpi-label">Capacity Lost</div>
      <div class="kpi-value mono">__WEAR_VAL__</div>
      <div class="kpi-sub mono">__LOST_WH__ &middot; Cycles: __CYCLES__</div>
    </div>
    <div class="kpi">
      <div class="kpi-label">Charge Control</div>
      <div class="kpi-value compact mono">__CHARGE_LIMIT__</div>
      <div class="kpi-sub mono">__CHARGE_LIMIT_SUB__ &middot; Boost: __CPU_BOOST__</div>
    </div>
  </div>

  <section>
    <div class="sec-head">
      <h2>Capacity &amp; Degradation History</h2>
      <span class="sec-note mono" id="cap-readout">__DAYS_LOGGED__</span>
    </div>
    __CAPACITY_BAR__
    <div class="forecast-bar">__FORECAST__</div>
    <div class="chart-wrap">__CAPACITY_SVG__</div>
  </section>

  <section>
    <div class="sec-head">
      <h2>Recent Charge &amp; Discharge Activity</h2>
      <span class="sec-note mono" id="rec-readout">__RECENT_SRC__</span>
    </div>
    <div class="chart-wrap">__RECENT_SVG__</div>
  </section>

  <section>
    <div class="sec-head">
      <h2>Monthly Usage &amp; Wear Summary</h2>
      <span class="sec-note mono">Calendar months</span>
    </div>
    __MONTHLY_TABLE__
  </section>

  <section>
    <div class="sec-head">
      <h2>Notable Capacity Drops</h2>
      <span class="sec-note mono">Day-over-day drop &ge; 0.5%</span>
    </div>
    __DROPS_TABLE__
  </section>

  <section>
    <div class="sec-head">
      <h2>Hardware Specification &amp; Recent Events</h2>
      <span class="sec-note mono">Live sysfs readings</span>
    </div>
    <div class="spec-grid">
      <div class="spec-item"><span class="spec-k">Manufacturer</span><span class="mono">__MFR__</span></div>
      <div class="spec-item"><span class="spec-k">Battery Model</span><span class="mono">__BAT_MODEL__</span></div>
      <div class="spec-item"><span class="spec-k">Chemistry</span><span class="mono">__TECH__</span></div>
      <div class="spec-item"><span class="spec-k">Design Capacity</span><span class="mono">__DESIGN_WH__</span></div>
      <div class="spec-item"><span class="spec-k">Full Charge Cap.</span><span class="mono">__FULL_WH__</span></div>
      <div class="spec-item"><span class="spec-k">Live Draw / Voltage</span><span class="mono">__DRAW_VOLT__</span></div>
    </div>
    <div style="margin-top:18px;">__EVENTS_TABLE__</div>
  </section>

  <footer class="foot mono">
    <span>BattGuard Offline Report &middot; Zero-overhead local telemetry</span>
    <span>__LOG_PATH__</span>
  </footer>
</main>
<script>
(function() {
  const root = document.documentElement;
  const btn = document.getElementById("themeBtn");
  const prefersDark = window.matchMedia && window.matchMedia("(prefers-color-scheme: dark)").matches;
  const saved = localStorage.getItem("bg-report-theme");
  function applyTheme(t) {
    root.setAttribute("data-theme", t);
    btn.textContent = t === "dark" ? "Light mode" : "Dark mode";
    btn.setAttribute("aria-pressed", t === "dark" ? "true" : "false");
  }
  applyTheme(saved || (prefersDark ? "dark" : "light"));
  btn.addEventListener("click", function() {
    const next = root.getAttribute("data-theme") === "dark" ? "light" : "dark";
    localStorage.setItem("bg-report-theme", next);
    applyTheme(next);
  });
  const tip = document.getElementById("tip");
  const defaults = {};
  function positionTip(x, y) {
    const tw = tip.offsetWidth || 180;
    const th = tip.offsetHeight || 28;
    const left = Math.max(8, Math.min(x + 12, window.innerWidth - tw - 8));
    const top = (y - th - 10 < 8) ? Math.min(y + 14, window.innerHeight - th - 8) : (y - th - 10);
    tip.style.left = left + "px";
    tip.style.top = Math.max(8, top) + "px";
  }
  document.querySelectorAll("[data-tip]").forEach(function(el) {
    const tid = el.getAttribute("data-target");
    const target = tid ? document.getElementById(tid) : null;
    if (target && !(tid in defaults)) defaults[tid] = target.textContent;
    function show(cx, cy) {
      const txt = el.getAttribute("data-tip");
      tip.textContent = txt;
      tip.style.display = "block";
      if (target) target.textContent = txt;
      if (typeof cx === "number") positionTip(cx, cy);
    }
    function hide() {
      tip.style.display = "none";
      if (target && tid in defaults) target.textContent = defaults[tid];
    }
    el.addEventListener("mouseenter", function(e) { show(e.clientX, e.clientY); });
    el.addEventListener("mousemove", function(e) { positionTip(e.clientX, e.clientY); });
    el.addEventListener("mouseleave", hide);
    el.addEventListener("focus", function() {
      const r = el.getBoundingClientRect();
      show(r.left + r.width / 2, r.top);
    });
    el.addEventListener("blur", hide);
    el.addEventListener("click", function(e) { show(e.clientX, e.clientY); });
  });
})();
</script>
</body>
</html>
"""


def generate_report(out_path: Path):
    snap = read_live_snapshot("report")
    rows = load_history()

    should_log = True
    if rows:
        last = rows[-1]
        age = (dt.datetime.now() - last["dt"]).total_seconds()
        state_changed = last["ac_online"] != snap["ac_online"]
        health_shifted = (
            last["health_pct"] is not None
            and snap["health_pct"] is not None
            and abs(last["health_pct"] - snap["health_pct"]) >= 0.3
        )
        if age < 1800 and not state_changed and not health_shifted:
            should_log = False
    if should_log:
        target_csv = SYSTEM_CSV if os.geteuid() == 0 else USER_CSV
        try:
            append_csv(target_csv, snap)
            rows = load_history()
        except OSError:
            pass

    if not rows:
        snap_copy = dict(snap)
        snap_copy["dt"] = dt.datetime.strptime(snap["timestamp"], "%Y-%m-%d %H:%M:%S")
        rows = [snap_copy]

    monthly = compute_monthly(rows)
    daily, drops = detect_degradation_events(rows)
    forecast = compute_forecast(daily)
    upower_pts = load_upower_recent(168)

    design_mwh = snap["energy_design_mwh"]
    full_mwh = snap["energy_full_mwh"]
    design_wh = design_mwh / 1000.0 if design_mwh else None
    full_wh = full_mwh / 1000.0 if full_mwh else None
    wear_pct = round(max(0.0, 100.0 - snap["health_pct"]), 1) if snap["health_pct"] is not None else None
    lost_wh = round(max(0.0, design_wh - full_wh), 1) if (design_wh and full_wh) else None
    tone, tag = health_tone(snap["health_pct"])

    cap_svg = svg_capacity_chart(daily, design_mwh)
    cap_bar = build_capacity_bar(full_wh, design_wh, snap["health_pct"], tone)
    recent_svg, recent_src = svg_recent_chart(upower_pts, rows)
    runtime_est = estimate_runtime_text(snap, full_wh)

    draw_w = (snap["power_mw"] / 1000.0) if snap["power_mw"] else None
    volt_v = (snap["voltage_mv"] / 1000.0) if snap["voltage_mv"] else None
    draw_volt = f"{fmt_num(draw_w, ' W', 1)} / {fmt_num(volt_v, ' V', 2)}"
    power_state = f"{'AC Connected' if snap['ac_online'] else 'On Battery'} · {snap['status']}"
    log_path = short_home_path(SYSTEM_CSV if SYSTEM_CSV.is_file() else USER_CSV)
    wear_str = (f"-{wear_pct:.1f}%" if wear_pct > 0 else "0.0%") if wear_pct is not None else "—"

    meta = snap["meta"]
    replacements = {
        "__HOST_MODEL__": html.escape(meta["host_model"]),
        "__OS_INFO__": html.escape(meta["os_info"]),
        "__DEVICE__": html.escape(meta["device"]),
        "__GENERATED__": html.escape(snap["timestamp"]),
        "__WATCHER_TONE__": meta["watcher_tone"],
        "__WATCHER_TEXT__": html.escape(meta["watcher_text"]),
        "__RUNTIME_EST__": html.escape(runtime_est),
        "__HEALTH_TONE__": tone,
        "__HEALTH_VAL__": fmt_num(snap["health_pct"], "%", 1),
        "__HEALTH_TAG__": tag,
        "__FULL_DESIGN_WH__": f"{fmt_num(full_wh, '', 1)} / {fmt_num(design_wh, ' Wh', 1)}",
        "__CHARGE_VAL__": fmt_num(snap["capacity_pct"], "%", 0),
        "__POWER_STATE__": html.escape(power_state),
        "__WEAR_VAL__": wear_str,
        "__LOST_WH__": f"{lost_wh:.1f} Wh lost" if lost_wh is not None else "—",
        "__CYCLES__": str(snap["cycle_count"]) if snap["cycle_count"] is not None else "N/A",
        "__CHARGE_LIMIT__": html.escape(meta["charge_limit"]),
        "__CHARGE_LIMIT_SUB__": html.escape(meta["charge_limit_sub"]),
        "__CPU_BOOST__": html.escape(meta["cpu_boost"]),
        "__DAYS_LOGGED__": f"{len(daily)} day(s) · {len(rows)} sample(s)",
        "__CAPACITY_BAR__": cap_bar,
        "__FORECAST__": html.escape(forecast),
        "__CAPACITY_SVG__": cap_svg,
        "__RECENT_SRC__": html.escape(recent_src),
        "__RECENT_SVG__": recent_svg,
        "__MONTHLY_TABLE__": build_monthly_table(monthly),
        "__DROPS_TABLE__": build_drops_table(drops),
        "__MFR__": html.escape(meta["manufacturer"]),
        "__BAT_MODEL__": html.escape(meta["model"]),
        "__TECH__": html.escape(meta["technology"]),
        "__DESIGN_WH__": fmt_num(design_wh, " Wh", 1),
        "__FULL_WH__": fmt_num(full_wh, " Wh", 1),
        "__DRAW_VOLT__": html.escape(draw_volt),
        "__EVENTS_TABLE__": build_events_table(rows),
        "__LOG_PATH__": html.escape(log_path),
    }

    pattern = re.compile("|".join(re.escape(k) for k in replacements))
    page = pattern.sub(lambda m: replacements[m.group(0)], HTML_TEMPLATE)

    out_path.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(
        mode="w", encoding="utf-8", dir=str(out_path.parent), prefix=".battguard-", suffix=".tmp", delete=False
    ) as tmp:
        tmp.write(page)
        tmp_path = Path(tmp.name)
    try:
        os.chmod(tmp_path, 0o644)
    except OSError:
        pass
    os.replace(tmp_path, out_path)
    return out_path, snap


def main():
    parser = argparse.ArgumentParser(description="BattGuard Battery Logger & Offline HTML Report")
    parser.add_argument("--log", metavar="EVENT", help="Append one zero-overhead telemetry sample and exit")
    parser.add_argument("--out", default=str(DEFAULT_OUT), help="Output HTML path")
    parser.add_argument("--open", action="store_true", help="Open report in default browser")
    parser.add_argument("--json", action="store_true", help="Print live snapshot as JSON")
    args = parser.parse_args()

    if args.log:
        snap = read_live_snapshot(args.log)
        target = SYSTEM_CSV if os.geteuid() == 0 else USER_CSV
        append_csv(target, snap)
        return

    if args.json:
        print(json.dumps(read_live_snapshot("json"), indent=2))
        return

    out_path, snap = generate_report(Path(args.out).expanduser())
    uri = out_path.resolve().as_uri()
    print("=== BattGuard Diagnostic Report ===")
    print(f"Health:  {fmt_num(snap['health_pct'], '%', 1)}  |  Charge: {fmt_num(snap['capacity_pct'], '%', 0)} ({snap['status']})")
    print(f"Report:  {out_path}")
    print(f"Open:    {uri}")

    if args.open:
        try:
            subprocess.Popen(
                ["xdg-open", str(out_path.resolve())],
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                start_new_session=True,
            )
        except OSError as exc:
            print(f"Could not launch browser automatically ({exc}). Open: {uri}")


if __name__ == "__main__":
    main()