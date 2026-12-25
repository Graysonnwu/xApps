"""把每个菜单功能都真做一遍：python3 Tests/engine.py。只在临时文件夹里折腾，会往废纸篓放几个“xmenu测试”开头的小文件，结束时自己清掉。"""
import json, os, shutil, subprocess, sys, tempfile, threading, zipfile, stat
here = os.path.dirname(os.path.abspath(__file__)); app = os.path.join(here, "../build/xMenu.app/Contents"); Z = app + "/Resources/7zz"
root = os.path.realpath(tempfile.mkdtemp(prefix="xmenu-test-")); home = root + "/home"; os.makedirs(home)
import atexit; atexit.register(shutil.rmtree, root, True)
good = bad = 0; trash = os.path.expanduser("~/.Trash")
def ok(name, cond, extra=""):
    global good, bad
    if cond: good += 1
    else: bad += 1; print("FAIL", name, extra)
def do(command, items=(), password=None, **kw):
    f = tempfile.mktemp(dir=root, suffix=".json"); json.dump(dict(command=command, items=list(items), trash=False, each=False, password=False) | kw, open(f, "w"))
    env = dict(os.environ, XMENU_HOME=home); env.pop("XMENU_PASSWORD", None)
    if password: env["XMENU_PASSWORD"] = password
    r = subprocess.run([app + "/MacOS/xMenu", "--perform", f], capture_output=True, text=True, env=env, timeout=60)
    lines = r.stdout.strip().split("\n"); return r.returncode, lines[0], [l.rstrip("/") for l in lines[1:]]
def box(name): d = f"{root}/{name}"; os.makedirs(d); return d
def put(path, text="x"): os.makedirs(os.path.dirname(path), exist_ok=True); open(path, "w").write(text); return path
def ls(d): return sorted(f for f in os.listdir(d))
def trashed(name):          # 只认、只删这次测试自己放进去的
    try: hit = [f for f in os.listdir(trash) if f.startswith(name)]
    except PermissionError: return None
    for f in hit:
        p = os.path.join(trash, f); shutil.rmtree(p) if os.path.isdir(p) and not os.path.islink(p) else os.remove(p)
    return len(hit)

# 压缩与解压
d = box("a"); put(d + "/资料 夹/说明*[1].txt", "你好"); put(d + "/资料 夹/.DS_Store"); os.symlink("说明*[1].txt", d + "/资料 夹/链接"); os.chmod(put(d + "/资料 夹/run.sh"), 0o755)
for t in ("7z", "zip"):
    c, m, r = do("compress", [d + "/资料 夹"], value=t); ok(f"压缩 {t}", c == 0 and r == [f"{d}/资料 夹.{t}"], (c, m, r))
    c, m, r = do("compress", [d + "/资料 夹"], value=t); ok(f"重名加编号 {t}", r == [f"{d}/资料 夹 2.{t}"], (c, m, r))
    c, m, r = do("extract", [f"{d}/资料 夹.{t}"]); out = r[0] if r else ""
    ok(f"解压 {t} 不覆盖原文件夹", c == 0 and os.path.basename(out).startswith("资料 夹 ") and ls(out) == ["run.sh", "说明*[1].txt", "链接"], (c, m, r))
    ok(f"{t} 保住链接和权限", os.path.islink(out + "/链接") and os.stat(out + "/run.sh").st_mode & 0o111 and open(out + "/说明*[1].txt").read() == "你好")
d = box("b"); fs = [put(d + "/-x.txt"), put(d + "/@y.txt"), put(d + "/*.txt"), put(d + "/z?.txt")]; put(d + "/other.txt")
c, m, r = do("compress", fs, value="7z"); names = subprocess.run([Z, "l", "-ba", "-slt", r[0]], capture_output=True, text=True).stdout if r else ""
ok("怪名字只压选中的四个", c == 0 and names.count("Path = ") == 4 and "other" not in names and r[0] == d + "/b.7z", (c, m, r, names))
c, m, r = do("extract", r); ok("多项解到同名文件夹", r == [d + "/b"] and len(ls(d + "/b")) == 4, (c, m, r))
c, m, r = do("compress", fs[:2], value="zip", each=True); ok("分别压缩", c == 0 and sorted(map(os.path.basename, r)) == ["-x.zip", "@y.zip"], (c, m, r))
d = box("c"); f = put(d + "/xmenu测试-原.txt", "keep")
c, m, r = do("compress", [f], value="7z", trash=True); ok("压缩后移走原文件", c == 0 and ls(d) == ["xmenu测试-原.7z"], (c, m, ls(d))); n = trashed("xmenu测试-原"); ok("原文件在废纸篓", n in (None, 1), n)
c, m, r = do("extract", [d + "/xmenu测试-原.7z"], trash=True); ok("解压后移走压缩包", ls(d) == ["xmenu测试-原.txt"] and open(f).read() == "keep", (c, m, ls(d))); trashed("xmenu测试-原")
# 密码
d = box("d"); put(d + "/密.txt", "s" * 99)
for t, pw in (("7z", "口令 p'1"), ("zip", "ascii p'1")):          # zip 格式不接受中文密码
    c, m, r = do("compress", [d + "/密.txt"], password=pw, value=t); ok(f"没要求就不加密 {t}", c == 0); os.remove(r[0])
    f = tempfile.mktemp(dir=root, suffix=".json"); json.dump(dict(command="compress", items=[d + "/密.txt"], value=t, trash=False, each=False, password=True), open(f, "w"))
    p = subprocess.run([app + "/MacOS/xMenu", "--perform", f], capture_output=True, text=True, env=dict(os.environ, XMENU_HOME=home, XMENU_PASSWORD=pw)); a = f"{d}/密.{t}"
    ok(f"加密 {t}", p.returncode == 0 and "+" in subprocess.run([Z, "l", "-slt", "-p" + pw, a], capture_output=True, text=True).stdout.split("Encrypted = ")[-1][:1], p.stdout)
    c, m, r = do("extract", [a], password=pw); ok(f"用密码解开 {t}", c == 0 and open(r[0]).read() == "s" * 99, (c, m, r)); r and os.remove(r[0])
    before = ls(d); c, m, r = do("extract", [a], password="错的"); ok(f"错密码不留东西 {t}", c == 3 and ls(d) == before, (c, m, ls(d)))
    c, m, r = do("extract", [a]); ok(f"没密码就取消 {t}", c == 3 and ls(d) == before, (c, m)); os.remove(a)
# 旧式中文 zip、单文件 gz、tar.gz、分卷、损坏、空包、来自网络
class G(zipfile.ZipInfo):
    def _encodeFilenameFlags(self): return self.filename.encode("gbk"), self.flag_bits & ~0x800
class U(zipfile.ZipInfo):
    def _encodeFilenameFlags(self): return self.filename.encode(), self.flag_bits & ~0x800
d = box("e")
for name, k in (("gbk", G), ("mac", U)):
    with zipfile.ZipFile(f"{d}/{name}.zip", "w") as z: z.writestr(k(f"{name}目录/测试.txt"), "x"); z.writestr("__MACOSX/._x", "x")
    c, m, r = do("extract", [f"{d}/{name}.zip"]); ok(f"中文名 {name}", r == [f"{d}/{name}目录"] and ls(r[0]) == ["测试.txt"], (c, m, r))
put(d + "/密目录/测试.txt", "m"); subprocess.run(["bsdtar", "--format", "zip", "--options", "zip:encryption=traditional,zip:hdrcharset=GB18030", "--passphrase", "pw9", "-cf", "gbk密.zip", "密目录"], cwd=d); shutil.rmtree(d + "/密目录")
c, m, r = do("extract", [d + "/gbk密.zip"], password="pw9"); ok("中文名又加密", r == [d + "/密目录"] and open(r[0] + "/测试.txt").read() == "m", (c, m, r)); c, m, r = do("extract", [d + "/gbk密.zip"], password="no"); ok("中文名加密错密码", c == 3 and not os.path.exists(d + "/密目录 2"), (c, m, r))
put(d + "/t/一.txt"); subprocess.run(["tar", "-czf", "t.tar.gz", "t"], cwd=d); shutil.rmtree(d + "/t"); c, m, r = do("extract", [d + "/t.tar.gz"]); ok("tar.gz 一步到底", r == [d + "/t"] and ls(r[0]) == ["一.txt"], (c, m, r))
put(d + "/单.txt", "g"); subprocess.run(["gzip", "单.txt"], cwd=d); c, m, r = do("extract", [d + "/单.txt.gz"]); ok("单个 gz", r == [d + "/单.txt"], (c, m, r))
open(d + "/xmenu测试-大.bin", "wb").write(os.urandom(300000)); subprocess.run([Z, "a", "-v100k", "xmenu测试-卷.7z", "xmenu测试-大.bin"], cwd=d, capture_output=True); os.remove(d + "/xmenu测试-大.bin")
vols = [f"{d}/{x}" for x in ls(d) if "卷" in x]; c, m, r = do("extract", vols, trash=True); ok("分卷解一次、全移走", len(vols) == 3 and r == [d + "/xmenu测试-大.bin"] and not [x for x in ls(d) if "卷" in x], (c, m, r, ls(d))); trashed("xmenu测试-卷")
put(d + "/坏.zip", "not a zip"); before = ls(d); c, m, r = do("extract", [d + "/坏.zip"]); ok("损坏的报错", c == 1 and ls(d) == before, (c, m))
subprocess.run(["xattr", "-w", "com.apple.quarantine", "0083;00000000;Safari;", d + "/gbk.zip"]); c, m, r = do("extract", [d + "/gbk.zip"]); ok("来自网络的标记带过去", subprocess.run(["xattr", "-p", "com.apple.quarantine", r[0] + "/测试.txt"], capture_output=True).returncode == 0, r)
with zipfile.ZipFile(d + "/slip.zip", "w") as z: z.writestr("../../逃.txt", "x"); z.writestr("ok.txt", "x")
do("extract", [d + "/slip.zip"]); ok("压缩包不能往外写", not os.path.exists(root + "/逃.txt") and not os.path.exists(os.path.dirname(root) + "/逃.txt"))
# 移动、复制、剪切
d = box("f"); f = put(d + "/x.txt", "1"); put(d + "/to/x.txt", "旧")
c, m, r = do("copy", [f], folder=d + "/to"); ok("复制不覆盖", r == [d + "/to/x 2.txt"] and open(d + "/to/x.txt").read() == "旧", (c, m, r))
c, m, r = do("move", [f], folder=d + "/to"); ok("移动不覆盖", r == [d + "/to/x 3.txt"] and not os.path.exists(f), (c, m, r))
c, m, r = do("move", [d + "/to/x.txt"], folder=d + "/to"); ok("原地移动什么都不做", c == 0 and r == [] and os.path.exists(d + "/to/x.txt"), (c, m, r))
c, m, r = do("move", [d + "/to"], folder=d + "/to"); ok("不能移进自己", c == 1 and os.path.exists(d + "/to/x.txt"), (c, m)); put(d + "/tofu/a"); c, m, r = do("move", [d + "/to"], folder=d + "/tofu"); ok("名字只是开头相同的可以", r == [d + "/tofu/to"], (c, m, r))
c, m, r = do("copy", [d + "/tofu/a"], folder="/Volumes/没有的盘"); ok("目的地不在时报错", c == 1, m)
json.dump(dict(items=[d + "/tofu/a", d + "/已删"], date=0), open(home + "/cut.json", "w")); c, m, r = do("paste", folder=d); ok("剪切后粘贴", r == [d + "/a"] and not os.path.exists(home + "/cut.json"), (c, m, r)); c, m, r = do("paste", folder=d); ok("没有可粘贴的", c == 1)
# 新建
for t, n in (("文本.txt", "未命名.txt"), ("Word 文档.docx", "未命名.docx"), ("Excel 表格.xlsx", "未命名.xlsx"), ("PPT 演示.pptx", "未命名.pptx")):
    c, m, r = do("newFile", folder=d, value=t); ok("新建 " + t, r == [f"{d}/{n}"], (c, m, r))
c, m, r = do("newFile", folder=d, value="文本.txt"); ok("新建重名", r == [d + "/未命名 2.txt"]); c, m, r = do("newFile", folder=d, value="../config.json"); ok("模板名不能跳出文件夹", c == 1, m)
# 小工具
d = box("g"); f = put(d + "/书.pdf"); c, m, r = do("wrap", [f]); ok("建文件夹", r == [d + "/书"] and ls(r[0]) == ["书.pdf"], (c, m, r))
put(d + "/无扩展"); c, m, r = do("wrap", [d + "/无扩展"]); ok("没扩展名也行", c == 0 and r == [d + "/无扩展 2"] and ls(r[0]) == ["无扩展"], (c, m, r))
q = d + "/xmenu测试-散"; put(q + "/xmenu测试-散", "同名"); put(q + "/b.txt"); put(d + "/b.txt", "旧"); put(q + "/.隐藏")
c, m, r = do("dissolve", [q]); ok("解散，含同名与重名", c == 0 and open(q).read() == "同名" and open(d + "/b.txt").read() == "旧" and os.path.exists(d + "/b 2.txt") and os.path.exists(d + "/.隐藏"), (c, m, ls(d))); trashed("xmenu测试-散")
f = put(d + "/锁.txt"); do("lock", [f]); ok("锁定", os.stat(f).st_flags & stat.UF_IMMUTABLE); do("lock", [f]); ok("解锁", not os.stat(f).st_flags & stat.UF_IMMUTABLE)
do("lock", [f]); os.chflags(f, 0); os.chmod(f, 0o444); os.chflags(f, stat.UF_IMMUTABLE); do("allowWrite", [f]); ok("允许写入", os.access(f, os.W_OK) and not os.stat(f).st_flags)
c, m, _ = do("hideExtension", [f]); c, m2, _ = do("hideExtension", [f]); ok("隐藏/显示扩展名", "隐藏" in m and "显示" in m2, (m, m2))
good_name = "测试文件说明.txt"
for tag, broken in (("UTF-8 当 GBK", "测试文件".encode().decode("gb18030")), ("GBK 当西文", "测试文件".encode("gbk").decode("latin1")), ("UTF-8 当西文", "测试文件".encode().decode("latin1")), ("网址编码", "%E6%B5%8B%E8%AF%95%E6%96%87%E4%BB%B6"), ("GBK 当 CP437", "测试文件".encode("gbk").decode("cp437"))):
    e = box("n" + tag); put(e + "/" + broken.replace("/", "_") + ".txt"); c, m, r = do("fixName", [e + "/" + broken + ".txt"]); ok("乱码 " + tag, r == [e + "/测试文件.txt"], (c, m, r))
for fine in ("café résumé.txt", "naïve.txt", "正常中文.txt", "日本語テスト.txt", "Übergrößenträger.txt", "100% 完成.txt", "a%20b.txt"):
    e = box("k" + fine); put(e + "/" + fine); c, m, r = do("fixName", [e + "/" + fine]); ok("好名字不动 " + fine, r == [], (m, r))
# 图片
d = box("h"); subprocess.run(["swift", "-"], input=f'''import AppKit
let c = CGContext(data: nil, width: 300, height: 200, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.displayP3)!, bitmapInfo: 1)!
c.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: 150, height: 200))
try! NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "{d}/图.png"))''', text=True)
def info(p): return subprocess.run(["sips", "-g", "format", "-g", "pixelWidth", "-g", "pixelHeight", "-g", "hasAlpha", p], capture_output=True, text=True).stdout
for t, fmt in (("jpg", "jpeg"), ("heic", "heic"), ("webp", "webp"), ("avif", "avif"), ("icns", "icns")):
    c, m, r = do("convert", [d + "/图.png"], value=t); ok("转 " + t, c == 0 and f"format: {fmt}" in info(r[0]) and (t == "icns" or "pixelWidth: 300" in info(r[0])), (c, m, r, info(r[0]) if r else ""))
c, m, r = do("convert", [d + "/图.webp", d + "/图.heic"], value="png"); ok("多张转 png 不覆盖", c == 0 and [os.path.basename(x) for x in r] == ["图 2.png", "图 3.png"], (c, m, r))
c, m, r = do("convert", [d + "/图.png"], value="appiconset"); s = json.load(open(r[0] + "/Contents.json")) if r else {}; ok("App 图标集", len(s.get("images", [])) == 11 and all(os.path.exists(r[0] + "/" + i["filename"]) for i in s["images"]) and "hasAlpha: no" in info(r[0] + "/ios_1024.png"), (c, m))
px = subprocess.run(["sips", "-s", "format", "bmp", d + "/图.jpg", "--out", d + "/o.bmp"], capture_output=True); b = open(d + "/o.bmp", "rb").read(); ok("透明处是白的", min(b[-12:-4]) > 235 or min(b[-4:]) > 235, b[-12:])
put(d + "/假.png"); c, m, r = do("convert", [d + "/假.png"], value="jpg"); ok("假图片报错", c == 1 and not os.path.exists(d + "/假.jpg"), m)
# 复核后补的
d = box("r1"); big = put(d + "/xmenu测试-卷.bin", ""); open(big, "wb").write(os.urandom(250000)); subprocess.run([Z, "a", "-v100k", d + "/xmenu测试-卷.7z", big], capture_output=True); os.remove(big)
for n in (1, 2, 3): os.rename(f"{d}/xmenu测试-卷.7z.00{n}", f"{d}/xmenu测试-卷.7z.00{n}")
put(d + "/xmenu测试-卷.7z.009", "不相干"); os.makedirs(d + "/xmenu测试-卷.7z.004")
c, m, r = do("extract", [d + "/xmenu测试-卷.7z.001"], trash=True); ok("只移走连着的分卷", c == 0 and "xmenu测试-卷.7z.009" in ls(d) and "xmenu测试-卷.7z.004" in ls(d) and "xmenu测试-卷.7z.003" not in ls(d) and "xmenu测试-卷.bin" in ls(d), (c, m, ls(d))); trashed("xmenu测试-卷")
for t in ("appiconset", "sparsebundle", "app", "rtfd", "xcodeproj", "logicx"):
    e = box("r2" + t); put(f"{e}/东西.{t}/里面.txt"); c, m, r = do("dissolve", [f"{e}/东西.{t}"]); ok(f"不拆 .{t}", c == 1 and os.path.exists(f"{e}/东西.{t}/里面.txt") and ls(e) == [f"东西.{t}"], (c, m, ls(e)))
d = box("r3"); put(d + "/外/里/a.txt"); put(d + "/外/b.txt"); c, m, r = do("dissolve", [d + "/外", d + "/外/里"]); ok("里外一起拆", c == 0 and ls(d) == ["a.txt", "b.txt"], (c, m, ls(d)))
d = box("r4"); put(d + "/" + "长" * 84 + "/a.txt"); c, m, r = do("dissolve", [d + "/" + "长" * 84]); ok("名字很长的也能拆", c == 0 and ls(d) == ["a.txt"], (c, m))
d = box("r5"); put(d + "/夹/a.b/里.txt"); put(d + "/a.b"); c, m, r = do("dissolve", [d + "/夹"]); ok("重名的文件夹编号加在最后", c == 0 and "a.b 2" in ls(d), (c, m, ls(d)))
d = box("r6"); f = put(d + "/私.txt"); os.chmod(f, 0o600); os.symlink("私.txt", d + "/链"); do("allowWrite", [d + "/链"]); ok("允许写入不放宽链接指向的文件", os.stat(f).st_mode & 0o777 == 0o600, oct(os.stat(f).st_mode))
d = box("r7"); put(d + "/锁/深/x.sh"); os.chmod(d + "/锁/深/x.sh", 0o555); os.chmod(d + "/锁/深", 0o555); subprocess.run(["tar", "czf", d + "/锁.tar.gz", "-C", d, "锁"]); subprocess.run(["xattr", "-w", "com.apple.quarantine", "0081;0;x;", d + "/锁.tar.gz"])
c, m, r = do("extract", [d + "/锁.tar.gz"]); q = subprocess.run(["xattr", "-p", "com.apple.quarantine", r[0] + "/深/x.sh"], capture_output=True, text=True).stdout if r else ""; ok("只读文件也标上来自网络，权限不变", "0081" in q and os.stat(r[0] + "/深/x.sh").st_mode & 0o777 == 0o555, (c, m, q))
d = box("r8"); put(d + "/t.txt", "hi"); subprocess.run([Z, "a", "-pabc", d + "/b.tar.zip", d + "/t.txt"], capture_output=True); os.remove(d + "/t.txt"); c, m, r = do("extract", [d + "/b.tar.zip"], password="abc"); ok("加密的 .tar.zip 解得开", c == 0, (c, m, r))
for bad_name in ("", ".", "..", "../config.json"): c, m, r = do("newFile", [], folder=d, value=bad_name); ok("模板名越界 " + repr(bad_name), c == 1, (c, m, r))
for p in subprocess.run(["find", root, "-type", "d", "-perm", "555"], capture_output=True, text=True).stdout.split("\n"): p and os.chmod(p, 0o755)
# 收尾
c, m, r = do("compress", [root + "/没有"], value="7z"); ok("文件不在时报错", c == 1, m)
os.makedirs(root + "/ro"); put(root + "/ro/a"); os.chmod(root + "/ro", 0o555); c, m, r = do("compress", [root + "/ro/a"], value="7z"); ok("只读文件夹报错", c == 1 and "不允许写入" in m, m); os.chmod(root + "/ro", 0o755)
left = subprocess.run(["find", root, "-name", ".*xmenu*"], capture_output=True, text=True).stdout; ok("没有残留的临时文件", not left, left)
for p in subprocess.run(["find", root, "-flags", "+uchg"], capture_output=True, text=True).stdout.split("\n"): p and os.chflags(p, 0)
print(f"通过 {good}，失败 {bad}"); sys.exit(bad > 0)
