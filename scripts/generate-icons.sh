#!/bin/sh
# Design/icon.svg.template からアプリと Web Extension のアイコンを書き出す。
# 必要なもの: rsvg-convert（brew install librsvg）
set -eu
cd "$(dirname "$0")/.."

command -v rsvg-convert >/dev/null 2>&1 || { echo "rsvg-convert が見つかりません。brew install librsvg で入れてください。" >&2; exit 1; }

template=Design/icon.svg.template
appicon=App/Assets.xcassets/AppIcon.appiconset
extension=WebExtension/Resources
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# render <名前> <背景の始点> <背景の終点> <通れる道> <塞がれた道> <遮断バー>
render() {
  sed -e "s/@@BG_FROM@@/$2/" -e "s/@@BG_TO@@/$3/" -e "s/@@OPEN@@/$4/g" \
      -e "s/@@BLOCKED@@/$5/" -e "s/@@BAR@@/$6/" "$template" > "$work/$1.svg"
}

render light  '#6366F1' '#2E1F9C' '#FFFFFF' '#A9ABFF' '#FF6B6B'
render dark   '#1C1B3A' '#0B0A1C' '#F4F4FF' '#6466C9' '#FF6B6B'
# 色合い調整用はグレースケール。明るさだけが使われる。
render tinted '#000000' '#000000' '#FFFFFF' '#6E6E6E' '#C8C8C8'

for variant in light dark tinted; do
  rsvg-convert -w 1024 -h 1024 "$work/$variant.svg" -o "$appicon/icon-$variant.png"
done

for size in 48 96 128 256 512; do
  rsvg-convert -w "$size" -h "$size" "$work/light.svg" -o "$extension/icon-$size.png"
done

echo "書き出しました: $appicon, $extension/icon-*.png"
