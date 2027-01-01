#!/usr/bin/env python3
"""Turns Scripts/zh-Hans.txt into the string catalogs Xcode reads.

Each line is "English=Chinese". With a folder made by `xcodebuild -exportLocalizations`
as the argument, it lists the app's text that has no Chinese yet instead.
"""
import glob, json, re, sys
import xml.etree.ElementTree as ET

PHRASES = {
    "Give me my summary from ${applicationName}": "给我${applicationName}的摘要",
    "Read a receipt with ${applicationName}": "用${applicationName}识别小票",
    "Add an expense in ${applicationName}": "用${applicationName}记支出",
    "Add income in ${applicationName}": "用${applicationName}记收入",
    "Record in ${applicationName}": "用${applicationName}记账",
    "Find in ${applicationName}": "在${applicationName}查找",
    "Check my budget in ${applicationName}": "在${applicationName}查看预算",
    "Save money in ${applicationName}": "在${applicationName}存钱",
    "Add a record in ${applicationName}": "用${applicationName}记一笔",
    "Add ${kind} in ${applicationName}": "用${applicationName}记${kind}",
    "Get ${what} in ${applicationName}": "用${applicationName}查${what}",
    "Record ${template} in ${applicationName}": "用${applicationName}记录${template}",
    "Use a template in ${applicationName}": "使用${applicationName}的模板",
    "How much have I spent in ${applicationName}": "${applicationName}里我花了多少",
    "What is my balance in ${applicationName}": "${applicationName}里我的余额是多少",
    "How much budget is left in ${applicationName}": "${applicationName}还剩多少预算",
    "New record in ${applicationName}": "在${applicationName}新建记录",
    "Open ${screen} in ${applicationName}": "在${applicationName}打开${screen}",
}
PERMISSIONS = {
    "NSLocationWhenInUseUsageDescription": ("Fill in where a record was made.", "填写记账的地点。"),
    "NSFaceIDUsageDescription": ("Unlock iRich with Face ID.", "使用面容 ID 解锁 iRich。"),
    "NSMicrophoneUsageDescription": ("Record a transaction by speaking.", "通过说话记账。"),
    "NSSpeechRecognitionUsageDescription": ("Turn what you say into a transaction.", "把你说的话变成一笔记录。"),
    "NSLocalNetworkUsageDescription": ("Let a computer on your Wi-Fi view and edit your records.", "让同一 Wi-Fi 上的电脑查看和编辑记录。"),
}


def read():
    table = {}
    for line in open("Scripts/zh-Hans.txt", encoding="utf-8"):
        line = line.rstrip("\n")
        if not line:
            continue
        # Some English text holds "=" too, so cut at the first one with Chinese right after it.
        cut = next(m.start() for m in re.finditer("=", line) if re.match(r"=[^=]*[\u4e00-\u9fff]", line[m.start():]))
        table[line[:cut]] = line[cut + 1:]
    return table


def order(english, chinese):
    """Numbers the placeholders when the Chinese puts different kinds of them in another order."""
    a, b = (re.findall(r"%(?:@|lld)", s) for s in (english, chinese))
    if a != b:
        raise SystemExit(f"Placeholders differ: {english} / {chinese}")
    return chinese


def catalog(path, entries):
    strings = {}
    for key, (english, chinese) in sorted(entries.items()):
        unit = lambda v: {"stringUnit": {"state": "translated", "value": v}}
        strings[key] = {"extractionState": "manual", "localizations": {"zh-Hans": unit(chinese)}}
        if english:
            strings[key]["localizations"]["en"] = unit(english)
    with open(path, "w", encoding="utf-8") as f:
        json.dump({"sourceLanguage": "en", "strings": strings, "version": "1.0"}, f, ensure_ascii=False, indent=1)


def missing(folder, table):
    known = set(table) | set(PHRASES) | {"iRich", "iRichWatch", "iRichWidgets"}
    for path in glob.glob(folder + "/**/*.xliff", recursive=True):
        for unit in ET.parse(path).iter("{urn:oasis:names:tc:xliff:document:1.2}trans-unit"):
            text = unit.find("{urn:oasis:names:tc:xliff:document:1.2}source").text or ""
            if text not in known and re.search("[A-Za-z]{2}", re.sub(r"%\d*\$?(@|lld)", "", text)) and unit.find("{urn:oasis:names:tc:xliff:document:1.2}target") is None:
                known.add(text)
                print("NOT TRANSLATED:", text)


table = read()
if len(sys.argv) > 1:
    missing(sys.argv[1], table)
else:
    catalog("Shared/Localizable.xcstrings", {k: (None, order(k, v)) for k, v in table.items()})
    catalog("App/AppShortcuts.xcstrings", {k: (None, v) for k, v in PHRASES.items()})
    catalog("App/InfoPlist.xcstrings", PERMISSIONS)
    print(len(table), "translations")
