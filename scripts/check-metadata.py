#!/usr/bin/env python3
"""fastlane/metadata の App Store 掲載文を検査する。

  python3 scripts/check-metadata.py

調べること:
  - 対象ロケールのフォルダと必須ファイルがそろっているか
  - 文字数の上限（name 30、subtitle 30、keywords 100、promotional_text 170、description 4000）
  - keywords の形式（カンマ区切り、カンマの前後に空白なし、空の項目なし、重複なし）
  - keywords が name / subtitle に出ている語を繰り返していないか
    （単語単位。複数形の s だけが違う語も重複とみなす。空白で区切らない言語は部分一致で調べる）
  - URL が全ロケールで同じか
問題があれば一覧を出して終了コード 1 で終わる。
"""
import os
import re
import sys
import unicodedata

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "fastlane", "metadata")
LOCALES = ["ja", "en-US", "en-GB", "en-AU", "en-CA", "zh-Hans", "zh-Hant", "ko",
           "es-ES", "es-MX", "fr-FR", "fr-CA", "de-DE", "it", "pt-BR", "pt-PT"]
LIMITS = {"name": 30, "subtitle": 30, "keywords": 100, "promotional_text": 170,
          "description": 4000, "release_notes": 4000}
REQUIRED = list(LIMITS) + ["privacy_url", "support_url"]
# 空白で単語を区切らない言語。語の重複を部分一致で調べる。
UNSPACED = {"ja", "zh-Hans", "zh-Hant", "ko"}


def read(locale, name):
    path = os.path.join(ROOT, locale, name + ".txt")
    if not os.path.isfile(path):
        return None
    with open(path, encoding="utf-8") as file:
        return unicodedata.normalize("NFC", file.read()).rstrip("\n")


def normalize(word):
    """大文字小文字、アクセント、複数形の s の違いを無視して比べるための形。"""
    word = unicodedata.normalize("NFD", word.lower())
    word = "".join(c for c in word if unicodedata.category(c) != "Mn")
    return word[:-1] if len(word) > 3 and word.endswith("s") else word


def words(text):
    return {normalize(w) for w in re.findall(r"\w+", text)}


problems = []
rows = []
urls = {}
for locale in LOCALES:
    if not os.path.isdir(os.path.join(ROOT, locale)):
        problems.append(f"{locale}: フォルダがない")
        continue
    texts = {name: read(locale, name) for name in REQUIRED}
    for name, text in texts.items():
        if text is None:
            problems.append(f"{locale}/{name}.txt: ファイルがない")
        elif not text.strip():
            problems.append(f"{locale}/{name}.txt: 空")
        elif name in LIMITS and len(text) > LIMITS[name]:
            problems.append(f"{locale}/{name}.txt: {len(text)} 文字（上限 {LIMITS[name]}）")
    for name in ("name", "subtitle", "keywords", "promotional_text"):
        if texts.get(name) and "\n" in texts[name]:
            problems.append(f"{locale}/{name}.txt: 改行が入っている")
    for name in ("privacy_url", "support_url"):
        urls.setdefault(name, set()).add(texts.get(name))

    name, subtitle, keywords = texts.get("name"), texts.get("subtitle"), texts.get("keywords")
    if not (name and subtitle and keywords):
        continue
    if not name.startswith("Short Blocker"):
        problems.append(f"{locale}/name.txt: 「Short Blocker」で始まっていない")
    if re.search(r",\s|\s,|^\s|\s$", keywords):
        problems.append(f"{locale}/keywords.txt: カンマの前後か端に空白がある")
    items = keywords.split(",")
    if any(not item for item in items):
        problems.append(f"{locale}/keywords.txt: 空の項目がある")
    seen = set()
    for item in items:
        key = normalize(item)
        if key in seen:
            problems.append(f"{locale}/keywords.txt: 「{item}」が重複している")
        seen.add(key)
    title_words = words(name) | words(subtitle)
    title_text = (name + " " + subtitle).lower()
    for item in items:
        for word in words(item):
            if word in title_words:
                problems.append(f"{locale}/keywords.txt: 「{item}」は name / subtitle の語と重複している")
        if locale in UNSPACED and item.lower() in title_text:
            problems.append(f"{locale}/keywords.txt: 「{item}」は name / subtitle に含まれている")
    rows.append((locale, name, subtitle, keywords))

for name, values in urls.items():
    if len(values) != 1:
        problems.append(f"{name}.txt: ロケールによって内容が違う")

for locale, name, subtitle, keywords in rows:
    print(f"{locale:8} name {len(name):2}/30  subtitle {len(subtitle):2}/30  keywords {len(keywords):3}/100  "
          f"promo {len(read(locale, 'promotional_text') or ''):3}/170  description {len(read(locale, 'description') or ''):4}/4000")

if problems:
    print(f"\n問題が {len(problems)} 件あります:")
    for problem in problems:
        print("  - " + problem)
    sys.exit(1)
print(f"\n{len(rows)} ロケール、問題なし")
