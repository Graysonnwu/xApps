#!/usr/bin/env python3
"""乱序测试：随机合盖、拔电、闲置、暂停、改设置、强杀、睡眠、唤醒，停稳后检查两条底线。不动真的背光和睡眠开关。
用法：fuzz.py [秒数] [随机种子]"""
import os, random, signal, subprocess, sys, tempfile, time, datetime
here = os.path.dirname(os.path.abspath(__file__)); seconds = float(sys.argv[1]) if len(sys.argv) > 1 else 40
seed = int(sys.argv[2]) if len(sys.argv) > 2 else random.randrange(10**6); random.seed(seed)
name = f"app.xawake.fuzz{seed}"; work = tempfile.mkdtemp(); os.chdir(work)
subprocess.run(["clang", "-Os", "-DTESTHOOK", "-DFAKE", "-DGRACE=1", "-DPATROL=1", f'-DLID_NAME="{name}"', "-Wno-unknown-attributes", f"{here}/../Sources/main.c", f"{here}/../Sources/agent.c",
                "-framework", "IOKit", "-framework", "CoreGraphics", "-framework", "CoreFoundation", "-o", "agent"], check=True)
def put(f, v): open(f, "w").write(str(v))
def flag(f, on): put(f, "") if on else os.path.exists(f) and os.remove(f)
def read(f, d): 
    try: return float(open(f).read() or d)
    except (OSError, ValueError): return d
def pref(k, t, v): subprocess.run(["defaults", "write", name, k, "-" + t, str(v)], check=True)
def poke(what="poke"): subprocess.run(["notifyutil", "-p", f"{name}.{what}"], check=True)
def status(): return int(subprocess.run(["notifyutil", "-g", f"{name}.status"], capture_output=True, text=True).stdout.split()[1])
def start():
    p = subprocess.Popen(["./agent", "--agent"])
    for _ in range(100):                                        # 状态里带上了它的进程号，才算登记完
        time.sleep(0.03)
        if status() >> 16 == p.pid: return p
    sys.exit("后台没有起来")
s = dict(lid=False, ac=True, idle=0, percent=60, battery=False, lidopt=True, dim=1, paused=0.0, asleep=False)
put("bright", 0.5); put("idle", 0); put("percent", 60); flag("ac", True); pref("dimAfter", "int", 1); pref("grace", "int", 1)
p = start(); steps = checks = bad = 0; log = []
def act():
    k = random.choice(["lid", "lid", "ac", "idle", "idle", "percent", "battery", "lidopt", "pause", "kill", "dim", "sleep", "wake"]); global p
    if s["asleep"] and k in ("kill", "battery", "lidopt", "dim", "pause", "idle", "sleep"): return      # 睡着时只会有这几样：合盖、插拔电、电量、唤醒
    if not s["asleep"] and k == "wake": return
    if k in ("lid", "ac"): s[k] = not s[k]; flag(k, s[k])
    elif k == "idle": s[k] = 0 if s[k] else 99; put(k, s[k])
    elif k == "percent": s[k] = random.choice([10, 60]); put(k, s[k])
    elif k == "battery": s[k] = not s[k]; pref("battery", "bool", str(s[k]).lower())
    elif k == "lidopt": s[k] = not s[k]; pref("lid", "bool", str(s[k]).lower())
    elif k == "dim": s[k] = random.choice([0, 1]); pref("dimAfter", "int", s[k])
    elif k == "pause": s["paused"] = time.time() + 1; pref("pausedUntil", "date", datetime.datetime.fromtimestamp(s["paused"] + 0.99, datetime.timezone.utc).strftime("%Y-%m-%d %H:%M:%S +0000")); s["paused"] += 1
    elif k == "kill": p.send_signal(signal.SIGKILL); p.wait(); p = start()
    elif k == "sleep": s["asleep"] = True; poke("sleep"); time.sleep(0.05)
    if k == "wake" or k == "lid" and s["asleep"] and not s["lid"]: s["asleep"] = False; poke("wake")          # 开盖必醒
    if k == "ac" and s["asleep"] and s["ac"] and s["lid"]: s["asleep"] = False; s["settle"] = time.time() + 1.2          # 合着盖睡着时插电：半醒，要接着保持
    log.append(k + ("" if k in ("kill", "pause", "sleep", "wake") else f"={s.get(k)}"))
    if k in ("battery", "lidopt", "pause", "dim"): poke("reload")
    elif k == "lid": poke()
    elif k in ("ac", "percent"): poke("power")          # 这三样系统会通知；闲置没有通知，要靠后台自己发现
end = time.time() + seconds
while time.time() < end:
    for _ in range(random.randint(1, 7)): act(); steps += 1; time.sleep(random.choice([0, 0.02, 0.1, 0.35]))
    time.sleep(max(0, s["paused"] - time.time()) + 3.4); checks += 1            # 宽限 1 秒加巡检 1 秒，足够停稳
    keep = not s["asleep"] and bool(s["ac"] or s["battery"] and s["percent"] > 20)
    if s["asleep"]: want = None
    elif keep and s["lid"]: want = 0 if s["lidopt"] else None
    elif s["lid"]: want = None
    else: want = 0 if keep and s["dim"] and s["idle"] else 0.5
    bright, blocked, now = read("bright", -1), read("blocked", 0), status()
    ok = (want is None or bright == want) and blocked == (1 if keep and s["lidopt"] else 0) and bool(now & 4) == keep
    if not ok: bad += 1; print("FAIL", dict(s), f"亮度 {bright} 应为 {want}，拦合盖 {blocked}，状态 {now % 256}，经过 {log[-8:]}")
p.terminate(); p.wait(); subprocess.run(["defaults", "delete", name], stderr=subprocess.DEVNULL)
try: os.remove(os.path.expanduser(f"~/Library/Preferences/{name}.plist"))          # defaults delete 会留下空壳
except OSError: pass
print(f"{'全部通过' if not bad else f'{bad} 次失败'}：{steps} 步、{checks} 次检查，种子 {seed}"); sys.exit(bool(bad))
