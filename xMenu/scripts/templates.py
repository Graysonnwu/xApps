"""生成空白的新建文件模板：templates.py 输出文件夹。Office 三件套是最小但完整的文件。"""
import sys, os, zipfile
out = sys.argv[1]; os.makedirs(out, exist_ok=True)
X = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n'
CT, REL, OFF = "http://schemas.openxmlformats.org/package/2006/content-types", "http://schemas.openxmlformats.org/package/2006/relationships", "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
def rels(*r): return X + f'<Relationships xmlns="{REL}">' + "".join(f'<Relationship Id="rId{i+1}" Type="{OFF}/{t}" Target="{p}"/>' for i, (t, p) in enumerate(r)) + "</Relationships>"
def make(name, main, parts, kinds):
    types = X + f'<Types xmlns="{CT}"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/>' + "".join(f'<Override PartName="/{p}" ContentType="application/vnd.openxmlformats-officedocument.{k}+xml"/>' for p, k in kinds.items()) + "</Types>"
    with zipfile.ZipFile(os.path.join(out, name), "w", zipfile.ZIP_DEFLATED) as z:
        for p, s in {"[Content_Types].xml": types, "_rels/.rels": rels(("officeDocument", main)), **parts}.items(): z.writestr(zipfile.ZipInfo(p, (2026, 1, 1, 0, 0, 0)), s, zipfile.ZIP_DEFLATED)

W = "http://schemas.openxmlformats.org/wordprocessingml/2006/main"
FONT = '<w:rFonts w:ascii="Calibri" w:hAnsi="Calibri" w:eastAsia="等线" w:cs="Times New Roman"/>'
make("Word 文档.docx", "word/document.xml", {
    "word/document.xml": X + f'<w:document xmlns:w="{W}"><w:body><w:p/><w:sectPr><w:pgSz w:w="11906" w:h="16838"/><w:pgMar w:top="1440" w:right="1800" w:bottom="1440" w:left="1800" w:header="851" w:footer="992" w:gutter="0"/></w:sectPr></w:body></w:document>',
    "word/styles.xml": X + f'<w:styles xmlns:w="{W}"><w:docDefaults><w:rPrDefault><w:rPr>{FONT}<w:sz w:val="21"/><w:szCs w:val="21"/><w:lang w:val="en-US" w:eastAsia="zh-CN"/></w:rPr></w:rPrDefault></w:docDefaults><w:style w:type="paragraph" w:default="1" w:styleId="Normal"><w:name w:val="Normal"/><w:qFormat/></w:style></w:styles>',
    "word/_rels/document.xml.rels": rels(("styles", "styles.xml"))},
    {"word/document.xml": "wordprocessingml.document.main", "word/styles.xml": "wordprocessingml.styles"})

S = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
make("Excel 表格.xlsx", "xl/workbook.xml", {
    "xl/workbook.xml": X + f'<workbook xmlns="{S}" xmlns:r="{OFF}"><sheets><sheet name="Sheet1" sheetId="1" r:id="rId1"/></sheets></workbook>',
    "xl/worksheets/sheet1.xml": X + f'<worksheet xmlns="{S}"><sheetData/></worksheet>',
    "xl/styles.xml": X + f'<styleSheet xmlns="{S}"><fonts count="1"><font><sz val="11"/><name val="等线"/></font></fonts><fills count="2"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill></fills><borders count="1"><border><left/><right/><top/><bottom/><diagonal/></border></borders><cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs><cellXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/></cellXfs></styleSheet>',
    "xl/_rels/workbook.xml.rels": rels(("worksheet", "worksheets/sheet1.xml"), ("styles", "styles.xml"))},
    {"xl/workbook.xml": "spreadsheetml.sheet.main", "xl/worksheets/sheet1.xml": "spreadsheetml.worksheet", "xl/styles.xml": "spreadsheetml.styles"})

A, P = "http://schemas.openxmlformats.org/drawingml/2006/main", "http://schemas.openxmlformats.org/presentationml/2006/main"
NS = f'xmlns:a="{A}" xmlns:r="{OFF}" xmlns:p="{P}"'
GROUP = '<p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="0" cy="0"/><a:chOff x="0" y="0"/><a:chExt cx="0" cy="0"/></a:xfrm></p:grpSpPr>'
def box(i, name, kind, y, h, text): return f'<p:sp><p:nvSpPr><p:cNvPr id="{i}" name="{name}"/><p:cNvSpPr><a:spLocks noGrp="1"/></p:cNvSpPr><p:nvPr><p:ph type="{kind}"{"" if kind != "body" else " idx=" + chr(34) + "1" + chr(34)}/></p:nvPr></p:nvSpPr><p:spPr>' + (f'<a:xfrm><a:off x="838200" y="{y}"/><a:ext cx="10515600" cy="{h}"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom>' if h else "") + f'</p:spPr><p:txBody><a:bodyPr/><a:lstStyle/><a:p>' + (f'<a:r><a:rPr lang="zh-CN"/><a:t>{text}</a:t></a:r>' if text else '<a:endParaRPr lang="zh-CN"/>') + '</a:p></p:txBody></p:sp>'
def tree(tag, extra, inner, tail=""): return X + f'<p:{tag} {NS}{extra}><p:cSld>' + (inner if inner.startswith("<p:bg>") else "") .split("<p:sp>")[0] + f'<p:spTree>{GROUP}' + (inner[inner.index("<p:sp>"):] if "<p:sp>" in inner else "") + f'</p:spTree></p:cSld>{tail}</p:{tag}>'
MAP = '<p:clrMap bg1="lt1" tx1="dk1" bg2="lt2" tx2="dk2" accent1="accent1" accent2="accent2" accent3="accent3" accent4="accent4" accent5="accent5" accent6="accent6" hlink="hlink" folHlink="folHlink"/>'
def level(size): return f'<a:lvl1pPr algn="l"><a:defRPr sz="{size}" kern="1200"><a:solidFill><a:schemeClr val="tx1"/></a:solidFill><a:latin typeface="+mn-lt"/><a:ea typeface="+mn-ea"/><a:cs typeface="+mn-cs"/></a:defRPr></a:lvl1pPr>'
colors = {"dk1": "000000", "lt1": "FFFFFF", "dk2": "44546A", "lt2": "E7E6E6", "accent1": "4472C4", "accent2": "ED7D31", "accent3": "A5A5A5", "accent4": "FFC000", "accent5": "5B9BD5", "accent6": "70AD47", "hlink": "0563C1", "folHlink": "954F72"}
font = '<a:latin typeface="Calibri"/><a:ea typeface="等线"/><a:cs typeface=""/>'
fill, line, effect = '<a:solidFill><a:schemeClr val="phClr"/></a:solidFill>', '<a:ln w="6350"><a:solidFill><a:schemeClr val="phClr"/></a:solidFill></a:ln>', '<a:effectStyle><a:effectLst/></a:effectStyle>'
make("PPT 演示.pptx", "ppt/presentation.xml", {
    "ppt/presentation.xml": X + f'<p:presentation {NS}><p:sldMasterIdLst><p:sldMasterId id="2147483648" r:id="rId1"/></p:sldMasterIdLst><p:sldIdLst><p:sldId id="256" r:id="rId2"/></p:sldIdLst><p:sldSz cx="12192000" cy="6858000"/><p:notesSz cx="6858000" cy="9144000"/></p:presentation>',
    "ppt/_rels/presentation.xml.rels": rels(("slideMaster", "slideMasters/slideMaster1.xml"), ("slide", "slides/slide1.xml"), ("theme", "theme/theme1.xml")),
    "ppt/slideMasters/slideMaster1.xml": tree("sldMaster", "", '<p:bg><p:bgRef idx="1001"><a:schemeClr val="bg1"/></p:bgRef></p:bg>' + box(2, "标题", "title", 365125, 1325563, "Title") + box(3, "正文", "body", 1825625, 4351338, "Text"), MAP + '<p:sldLayoutIdLst><p:sldLayoutId id="2147483649" r:id="rId1"/></p:sldLayoutIdLst><p:txStyles><p:titleStyle>' + level(4400) + "</p:titleStyle><p:bodyStyle>" + level(2800) + "</p:bodyStyle><p:otherStyle>" + level(1800) + "</p:otherStyle></p:txStyles>"),
    "ppt/slideMasters/_rels/slideMaster1.xml.rels": rels(("slideLayout", "../slideLayouts/slideLayout1.xml"), ("theme", "../theme/theme1.xml")),
    "ppt/slideLayouts/slideLayout1.xml": tree("sldLayout", ' type="obj" preserve="1"', box(2, "标题", "title", 0, 0, "Title") + box(3, "正文", "body", 0, 0, "Text"), "<p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr>"),
    "ppt/slideLayouts/_rels/slideLayout1.xml.rels": rels(("slideMaster", "../slideMasters/slideMaster1.xml")),
    "ppt/slides/slide1.xml": tree("sld", "", box(2, "标题", "title", 0, 0, "") + box(3, "正文", "body", 0, 0, ""), "<p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr>"),
    "ppt/slides/_rels/slide1.xml.rels": rels(("slideLayout", "../slideLayouts/slideLayout1.xml")),
    "ppt/theme/theme1.xml": X + f'<a:theme xmlns:a="{A}" name="Office"><a:themeElements><a:clrScheme name="Office">' + "".join(f'<a:{k}><a:srgbClr val="{v}"/></a:{k}>' for k, v in colors.items()) + f'</a:clrScheme><a:fontScheme name="Office"><a:majorFont>{font}</a:majorFont><a:minorFont>{font}</a:minorFont></a:fontScheme><a:fmtScheme name="Office"><a:fillStyleLst>{fill * 3}</a:fillStyleLst><a:lnStyleLst>{line * 3}</a:lnStyleLst><a:effectStyleLst>{effect * 3}</a:effectStyleLst><a:bgFillStyleLst>{fill * 3}</a:bgFillStyleLst></a:fmtScheme></a:themeElements></a:theme>'},
    {"ppt/presentation.xml": "presentationml.presentation.main", "ppt/slideMasters/slideMaster1.xml": "presentationml.slideMaster", "ppt/slideLayouts/slideLayout1.xml": "presentationml.slideLayout", "ppt/slides/slide1.xml": "presentationml.slide", "ppt/theme/theme1.xml": "theme"})
for name in ["文本.txt", "Markdown.md"]: open(os.path.join(out, name), "w").close()
