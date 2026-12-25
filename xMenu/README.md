# xMenu

访达右键里的常用功能，替代 FastZip 和超级右键。

- **压缩**：7z、zip、加密 7z、分别压缩、压缩后把原文件移到废纸篓（先检查压缩包完好才移）
- **解压**：zip、7z、rar、tar 系列、分卷；认得旧式中文文件名；从不覆盖已有文件
- **转换图片**：JPG、PNG、WebP、HEIC、AVIF、ICNS、App 图标集
- **新建文件**：txt、md、docx、xlsx、pptx，也能放自己的模板
- **移动 / 复制 / 剪切**到常用或最近的位置，拷贝路径，用终端或 VS Code 打开
- **更多**：隔空投送、用文件名建文件夹、解散文件夹、锁定、隐藏扩展名、修复乱码文件名、允许写入

打开 xMenu 可以关掉不用的项。平时只有访达里的一小块在，主程序做完事 8 秒后退出。

## 构建

```
./scripts/build.sh      # 只要 Command Line Tools，和 brew install sevenzip
python3 Tests/engine.py # 每个功能真做一遍，只动临时文件夹
./scripts/install.sh    # 装到“应用程序”并在访达启用
```

转 WebP 需要 `brew install webp`。加密 zip 不支持中文密码，所以菜单里只给加密 7z。
解压旧式中文 zip 且有密码时，密码会短暂出现在进程参数里（系统的 tar 只收参数）。

## 文件

- `Sources/Extension` 访达里的菜单，只把请求写成文件，再叫醒主程序
- `Sources/App` 主程序：干活、进度、密码框、设置
- `~/Library/Application Support/xMenu/` 设置、模板

卸载：删掉 `/Applications/xMenu.app` 和上面这个文件夹。
