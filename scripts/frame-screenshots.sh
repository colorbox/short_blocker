#!/bin/sh
# fastlane/screenshots-raw の画像に見出しと背景を付け、App Store 提出用として
# fastlane/screenshots に書き出す。大きさは元の画像と同じ（App Store の規定サイズ）。
# 検索結果には先頭の 3 枚が並ぶので、01〜03 に伝えたいことを置いている。
# 見出しの文言は Design/captions.tsv にある（言語ごと）。地域違いのロケール（en-GB など）には
# 元の言語の画像をそのまま複製する。
# 必要なもの: ImageMagick（brew install imagemagick）、rsvg-convert（brew install librsvg）
set -eu
cd "$(dirname "$0")/.."

raw=fastlane/screenshots-raw
out=fastlane/screenshots
. scripts/caption-lib.sh

command -v magick >/dev/null 2>&1 || { echo "ImageMagick が見つかりません。brew install imagemagick で入れてください。" >&2; exit 1; }
command -v rsvg-convert >/dev/null 2>&1 || { echo "rsvg-convert が見つかりません。brew install librsvg で入れてください。" >&2; exit 1; }
ls "$raw"/*/*.png >/dev/null 2>&1 || { echo "$raw に画像がありません。先に bundle exec fastlane ios screenshots を実行してください。" >&2; exit 1; }
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# 見出し 2 行を、透明な背景の画像として書き出す（フォントは言語に合わせる）。
# caption_image <言語> <画像の名前> <幅> <文字の最大サイズ> <出力>
caption_image() {
  key=$(printf '%s' "$2" | sed -E 's/^.*-([0-9]{2}-[A-Za-z]+)\.png$/\1/')
  line1=$(caption_line "$1" "$key" 1) || { echo "見出しが決まっていない画像です: $1 $2" >&2; return 1; }
  line2=$(caption_line "$1" "$key" 2)
  size=$(fit_size "$line1" "$line2" $(($3 * 90 / 100)) "$4")
  box=$((size * 13 / 5))
  cat > "$work/caption.svg" <<SVG
<svg xmlns="http://www.w3.org/2000/svg" width="$3" height="$box" viewBox="0 0 $3 $box">
  <g font-family="$(caption_font "$1")" font-weight="700" font-size="$size" fill="#FFFFFF" text-anchor="middle">
    <text x="$(($3 / 2))" y="$size">$(xml_escape "$line1")</text>
    <text x="$(($3 / 2))" y="$((size * 9 / 4))">$(xml_escape "$line2")</text>
  </g>
</svg>
SVG
  rsvg-convert "$work/caption.svg" -o "$5"
}

for language in "$raw"/*/; do
  language=$(basename "$language")
  # いったん作業用の場所に書き出し、すべて成功してから置き換える（途中で失敗しても前回の画像を残す）。
  mkdir -p "$work/$language"
  for source in "$raw/$language"/*.png; do
    name=$(basename "$source")
    size=$(magick identify -format '%w %h' "$source")
    width=${size% *}
    height=${size#* }
    # 縦長（iPhone）は幅いっぱいに近い文字、横幅のある iPad は控えめにする。
    if [ $((height * 10 / width)) -ge 18 ]; then point=$((width * 72 / 1000)); else point=$((width * 52 / 1000)); fi
    text_top=$((height * 45 / 1000))
    bottom=$((height * 3 / 100))
    # 見出し 2 行ぶんの高さと余白を除いた残りに画面を収める。
    shot_height=$((height - text_top - point * 3 - bottom - height * 3 / 100))
    shot_width=$((width * shot_height / height))
    radius=$((shot_width * 6 / 100))
    caption_image "$language" "$name" "$width" "$point" "$work/caption.png"

    magick -size "${width}x${height}" gradient:'#6366F1-#2E1F9C' \
      \( "$source" -resize "${shot_width}x${shot_height}!" -alpha set \
         \( -size "${shot_width}x${shot_height}" xc:black -fill white \
            -draw "roundrectangle 0,0 $((shot_width - 1)),$((shot_height - 1)) ${radius},${radius}" \) \
         -alpha off -compose CopyAlpha -composite \
         \( +clone -background '#0B0A1C' -shadow "45x$((width / 50))+0+$((width / 80))" \) \
         +swap -background none -compose over -layers merge +repage \) \
      -gravity south -geometry "+0+${bottom}" -compose over -composite \
      "$work/caption.png" -gravity north -geometry "+0+${text_top}" -compose over -composite \
      -alpha off -resize "${width}x${height}!" \
      -strip -define png:exclude-chunks=date,time "$work/$language/$name"
  done
  mkdir -p "$out/$language"
  rm -f "$out/$language"/*.png
  mv "$work/$language"/*.png "$out/$language/"
  for copy in $(regional_copies "$language"); do
    mkdir -p "$out/$copy"
    rm -f "$out/$copy"/*.png
    cp "$out/$language"/*.png "$out/$copy/"
  done
done

echo "書き出しました: $out"
