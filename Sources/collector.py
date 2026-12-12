"""单次 Linux 资源采样。输入是受限的服务名，输出只包含监控所需字段。"""
import datetime as dt
import json
import math
import os
from pathlib import Path
import re
import subprocess
import sys
import time

# 宿主程序把选中的服务名编码为 JSON 数组，固定的 SSH 命令不接收这些参数。
WATCHED = globals().get("WATCHED", [])
HISTORY_DIRS = (Path("/var/log/sysstat"), Path("/var/log/sa"))


def command(args, timeout=2):
    try:
        result = subprocess.run(args, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                                stderr=subprocess.DEVNULL, text=True, timeout=timeout,
                                env={"LC_ALL": "C", "PATH": "/usr/sbin:/usr/bin:/sbin:/bin",
                                     "SYSTEMD_COLORS": "0"})
        if result.returncode == 0:
            return result.stdout.strip()
    except (OSError, subprocess.SubprocessError, UnicodeError):
        pass
    return None


def number(value):
    return value if type(value) is int and 0 <= value < 2**62 else None


def digits(value):
    if isinstance(value, str) and value.isascii() and value.isdigit() and len(value) < 20:
        return number(int(value))
    return None


def watched_units(items):
    if not isinstance(items, list) or len(items) > 24:
        raise ValueError("invalid units")
    names = []
    for item in items:
        if not isinstance(item, str) or not re.fullmatch(r"[a-zA-Z0-9_][a-zA-Z0-9_.@-]{0,79}", item):
            raise ValueError("invalid unit")
        name = item if item.endswith((".service", ".timer", ".socket")) else item + ".service"
        if name not in names:
            names.append(name)
    return names


def unit_states(items):
    names = watched_units(items)
    if not names:
        return {}
    props = "Id,Names,LoadState,ActiveState,SubState,UnitFileState,NRestarts,MemoryCurrent,ActiveEnterTimestampMonotonic"
    raw = command(["systemctl", "show", "--no-pager", "-p", props, "--", *names], timeout=3)
    result = {}
    for block in (raw or "").split("\n\n"):
        row = dict(line.split("=", 1) for line in block.splitlines() if "=" in line)
        aliases = set(row.get("Names", "").split()) | {row.get("Id")}
        for name in names:
            if name not in aliases or row.get("LoadState") != "loaded":
                continue
            result[name] = {
                "state": row.get("ActiveState"), "sub": row.get("SubState"),
                "mode": row.get("UnitFileState"),
                "restarts": digits(row.get("NRestarts")), "memory": digits(row.get("MemoryCurrent")),
                "since": digits(row.get("ActiveEnterTimestampMonotonic")),
            }
    # 明确标记未找到的单元，不能把查询失败当作一切正常。
    return {name: result.get(name, {}) for name in names}


def system_checks():
    if not Path("/run/systemd/system").is_dir():
        return {"systemd": False}
    failed = command(["systemctl", "--failed", "--no-pager", "--no-legend", "--plain"])
    synced = command(["timedatectl", "show", "-p", "NTPSynchronized", "--value"])
    return {"systemd": True,
            "failed": len(failed.splitlines()) if failed is not None else None,
            "synced": synced == "yes" if synced in ("yes", "no") else None}


def system_name():
    try:
        for line in Path("/etc/os-release").read_text(encoding="utf-8").splitlines():
            if line.startswith("PRETTY_NAME="):
                label = line.partition("=")[2].strip('"\'')
                if label.isprintable() and 0 < len(label) <= 64:
                    return label
    except (OSError, UnicodeError):
        pass
    return "Linux"


def main_interface():
    routes = []
    try:
        for row in Path("/proc/net/route").read_text().splitlines()[1:]:
            p = row.split()
            if (len(p) >= 8 and p[1] == p[7] == "00000000" and p[6].isdigit()
                    and p[0] != "lo" and re.fullmatch(r"[\w.-]{1,20}", p[0])):
                routes.append((int(p[6]), p[0]))
    except OSError:
        pass
    if routes:
        return min(routes)[1]
    try:
        for row in Path("/proc/net/ipv6_route").read_text().splitlines():
            p = row.split()
            if (len(p) >= 10 and p[0] == "0" * 32 and p[1] == "00"
                    and p[-1] != "lo" and re.fullmatch(r"[\w.-]{1,20}", p[-1])):
                return p[-1]
    except OSError:
        pass
    return None


def counters(iface):
    stamp = time.monotonic()
    lines = Path("/proc/stat").read_text().splitlines()
    cpu = [int(v) for v in lines[0].split()[1:9]]
    rx = tx = None
    for row in Path("/proc/net/dev").read_text().splitlines()[2:]:
        label, _, data = row.partition(":")
        if label.strip() == iface:
            vals = data.split()
            rx, tx = int(vals[0]), int(vals[8])
    return stamp, cpu, rx, tx


def rate(new, old, interval):
    if new is None or old is None or new < old or interval <= 0:
        return None
    return round((new - old) / interval)


def resources(iface, first):
    # 在一次独立的空闲等待期间测量，避免把本脚本的服务查询开销算入 CPU 使用率。
    time.sleep(max(0, 1 - (time.monotonic() - first[0])))
    t, values, rx, tx = counters(iface)
    elapsed = t - first[0]
    jumps = [max(0, b-a) for a, b in zip(first[1], values)]
    total = sum(jumps)
    if not total or len(jumps) < 8:
        raise ValueError("invalid cpu sample")
    busy = jumps[0] + jumps[1] + jumps[2] + jumps[5] + jumps[6]
    mem = {m[0]: int(m[1]) * 1024 for m in re.findall(
        r"^(\w+):\s+(\d+) kB", Path("/proc/meminfo").read_text(), re.M)}
    fs = os.statvfs("/")
    used = (fs.f_blocks - fs.f_bfree) * fs.f_frsize
    available = fs.f_bavail * fs.f_frsize
    return {
        "cpu": round(busy * 100 / total, 1), "wait": round(jumps[4] * 100 / total, 1),
        "steal": round(jumps[7] * 100 / total, 1), "cores": os.cpu_count(),
        "load": [round(v, 2) for v in os.getloadavg()],
        "ram": mem["MemTotal"], "available": mem["MemAvailable"],
        "swap": mem["SwapTotal"], "swapFree": mem["SwapFree"],
        "disk": fs.f_blocks * fs.f_frsize, "diskUsed": used, "diskFree": available,
        "inodes": round(100 * (1 - fs.f_ffree / fs.f_files), 1) if fs.f_files else None,
        "download": rate(rx, first[2], elapsed), "upload": rate(tx, first[3], elapsed),
        "interface": iface, "received": rx, "sent": tx, "interval": round(elapsed, 2),
    }


def historical_point(row, ram, iface):
    stamp = row["timestamp"]
    when = dt.datetime.fromisoformat(stamp["date"] + "T" + stamp["time"])
    if stamp["utc"] in (True, 1, "1", "true", "yes"):
        when = when.replace(tzinfo=dt.timezone.utc)
    cpu = next(v for v in row["cpu-load"] if v["cpu"] == "all")
    busy = 100 - cpu["idle"] - cpu["iowait"] - cpu["steal"]
    memory = 100 * (1 - row["memory"]["avail"] * 1024 / ram)
    net = next((v for v in row.get("network", {}).get("net-dev", [])
                if v["iface"] == iface), {})
    def speed(key):
        val = net.get(key)
        if val is not None and math.isfinite(val) and 0 <= val < 10**12:
            return round(val * 1024)
        return None
    if not -0.1 <= busy <= 100.1 or not 0 <= memory <= 100:
        raise ValueError("invalid metric")
    return {"time": int(when.timestamp()), "cpu": round(min(100, max(0, busy)), 1),
            "ram": round(memory, 1), "download": speed("rxkB"), "upload": speed("txkB")}


def history(ram, iface, now):
    series = {}
    for seconds in (86400, 0):
        day = time.localtime(now - seconds)
        file = next((p for d in HISTORY_DIRS for fmt in ("sa%d", "sa%Y%m%d")
                     if (p := d / time.strftime(fmt, day)).is_file()), None)
        if file is None:
            continue
        raw = command(["sadf", "-j", str(file), "--", "-ur", "-n", "DEV"])
        try:
            rows = json.loads(raw or "{}")["sysstat"]["hosts"][0]["statistics"]
        except (KeyError, ValueError, TypeError, IndexError):
            continue
        for row in rows:
            try:
                item = historical_point(row, ram, iface)
                if now - 86400 <= item["time"] <= now:
                    series[item["time"]] = item
            except (KeyError, TypeError, ValueError, OverflowError, StopIteration, AttributeError):
                continue
    return [series[t] for t in sorted(series)[-288:]]


def snapshot(include_history):
    iface = main_interface()
    units = unit_states(WATCHED)
    checks = system_checks()
    values = resources(iface, counters(iface))
    trend = history(values["ram"], iface, time.time()) if include_history else None
    return {
        "schema": 1, "at": int(time.time()), "system": system_name(), "kernel": os.uname().release,
        "uptime": int(float(Path("/proc/uptime").read_text().split()[0])),
        "resources": values, "units": units, "checks": checks, "history": trend,
    }


if __name__ == "__main__":
    try:
        print(json.dumps(snapshot(sys.argv[1:] == ["history"]), allow_nan=False,
                         separators=(",", ":")))
    except Exception:
        sys.exit(42)
