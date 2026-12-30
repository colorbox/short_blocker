#!/bin/sh
# Design/creative.svg.template から、App Store のクリエイティブアセット（iOS 27 以降で表示）を書き出す。
#   header-21x9.png    プロダクトページのヘッダ用
#   search-3x2.png     検索結果用
#   universal-16x9.png ヘッダと検索結果の兼用（上の 2 枚の代わりに 1 枚で済ませる場合）
# 大きさとセーフエリアは Apple の「クリエイティブアセットの仕様」による。
# アップロードは App Store Connect の「アセットライブラリ」から手で行う（fastlane は未対応）。
# 必要なもの: rsvg-convert（brew install librsvg）、ImageMagick（brew install imagemagick）
set -eu
cd "$(dirname "$0")/.."

for tool in rsvg-convert magick bc; do
  command -v "$tool" >/dev/null 2>&1 || { echo "$tool が見つかりません。" >&2; exit 1; }
done

template=Design/creative.svg.template
out=fastlane/creative-assets/ja
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$out"

calc() { echo "scale=4; $1" | bc; }

# render <名前> <幅> <高さ> <セーフエリアの x> <y> <幅> <高さ>
render() {
  name=$1 w=$2 h=$3 sx=$4 sy=$5 sw=$6 sh=$7
  # 内容の枠（1400 x 640）がセーフエリアに収まる最大の倍率にし、セーフエリアの中央に置く。
  scale_w=$(calc "$sw / 1400")
  scale_h=$(calc "$sh / 640")
  if [ "$(echo "$scale_w < $scale_h" | bc)" -eq 1 ]; then scale=$scale_w; else scale=$scale_h; fi
  cx=$(calc "$sx + ($sw - 1400 * $scale) / 2")
  cy=$(calc "$sy + ($sh - 640 * $scale) / 2")
  # 背景の飾りは高さいっぱいより少し大きくし、左右の端に寄せる。
  deco=$(calc "$h * 1.5 / 1024")
  deco_y=$(calc "0 - $h * 0.25")
  deco_left=$(calc "0 - 512 * $deco + $w * 0.07")
  deco_right=$(calc "$w * 0.93 - 512 * $deco")
  sed -e "s/@@W@@/$w/g" -e "s/@@H@@/$h/g" \
      -e "s/@@CONTENT_X@@/$cx/" -e "s/@@CONTENT_Y@@/$cy/" -e "s/@@CONTENT_SCALE@@/$scale/" \
      -e "s/@@DECO_SCALE@@/$deco/g" -e "s/@@DECO_Y@@/$deco_y/g" \
      -e "s/@@DECO_LEFT_X@@/$deco_left/" -e "s/@@DECO_RIGHT_X@@/$deco_right/" \
      "$template" > "$work/$name.svg"
  rsvg-convert -w "$w" -h "$h" "$work/$name.svg" -o "$work/$name-raw.png"
  # アルファチャンネル（透過）は使えないので取り除く。
  magick "$work/$name-raw.png" -alpha off -strip -define png:exclude-chunks=date,time "PNG24:$out/$name.png"
}

render header-21x9    3840 1646 1097 493 1646 661
render search-3x2     3840 2560  836 765 2168 1030
render universal-16x9 5244 2950 1921 660 1402 962

magick identify -format '%f: %w x %h, アルファ=%A\n' "$out"/*.png
