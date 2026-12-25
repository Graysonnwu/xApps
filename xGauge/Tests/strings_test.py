#!/usr/bin/env python3
"""源码里的每句话在三种翻译里都有，且占位符一致；翻译里没有多余的。"""
import re, sys, glob, os
os.chdir(os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))

def literal(s, i):
    """从左引号之后读一个 Swift 字符串，插值换成占位符。返回文字和右引号之后的位置。"""
    out = ""
    while s[i] != '"':
        if s.startswith("\\(", i):
            depth, j = 1, i + 2
            while depth:
                if s[j] == '"': _, j = literal(s, j + 1); continue
                depth += {"(": 1, ")": -1}.get(s[j], 0); j += 1
            inner = s[i + 2:j - 1].strip()
            whole = re.fullmatch(r"Int\(.*\)|m [/%] 60|m|s|s / \d+|s % 3600 / 60|c|i \+ 1|pid|[a-z]+ / \d+|[a-z]+ % \d+ / \d+", inner)
            out += "%lld" if whole and inner != "pid" else "%d" if inner == "pid" else "%@"; i = j
        elif s[i] == "\\": out += s[i:i + 2]; i += 2
        else: out += s[i]; i += 1
    return out, i + 1

used = {}
for path in glob.glob("Sources/*.swift"):
    s = open(path).read()
    for m in re.finditer(r'\bL\("', s): used.setdefault(literal(s, m.end())[0], path)
for path in glob.glob("Sources/*.m"):
    for m in re.finditer(r'NSLocalizedString\(@"((?:[^"\\]|\\.)*)"', open(path).read()): used.setdefault(m[1], path)

norm = lambda k: k.replace("%d", "%lld")
marks = lambda t: sorted(re.sub(r"\d+\$", "", m) for m in re.findall(r"%(?:\d+\$)?(?:\.\d+)?(?:lld|@|d|f)", t.replace("%%", "")))
bad = 0
for path in sorted(glob.glob("Resources/*.lproj/Localizable.strings")):
    if "zh-Hans" in path: continue          # 源码里写的就是简体
    table = {norm(k): v for k, v in re.findall(r'^"((?:[^"\\]|\\.)*)" = "((?:[^"\\]|\\.)*)";$', open(path).read(), re.M)}
    keys = {norm(k) for k in used}
    for k in sorted(keys - table.keys()): print(path, "缺：", k); bad += 1
    for k in sorted(table.keys() - keys): print(path, "多：", k); bad += 1
    for k in keys & table.keys():
        if marks(k) != marks(norm(table[k])): print(path, "占位符不符：", k, "→", table[k]); bad += 1
print(f"{len(used)} 句", "通过" if not bad else f"{bad} 处不对"); sys.exit(bad > 0)
