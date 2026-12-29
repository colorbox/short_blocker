#!/bin/sh
# fastlane/screenshots-raw の画像に見出しと背景を付け、App Store 提出用として
# fastlane/screenshots に書き出す。大きさは元の画像と同じ（App Store の規定サイズ）。
# 検索結果には先頭の 3 枚が並ぶので、01〜03 に伝えたいことを置いている。
# 必要なもの: ImageMagick（brew install imagemagick）
# 見出しのフォントは FONT=<フォントファイル> で変えられる。
set -eu
cd "$(dirname "$0")/.."

raw=fastlane/screenshots-raw
out=fastlane/screenshots
font=${FONT:-/System/Library/Fonts/ヒラギノ角ゴシック W6.ttc}

command -v magick >/dev/null 2>&1 || { echo "ImageMagick が見つかりません。brew install imagemagick で入れてください。" >&2; exit 1; }
[ -f "$font" ] || { echo "フォントが見つかりません: $font（FONT=<フォントファイル> で指定できます）" >&2; exit 1; }
ls "$raw"/*/*.png >/dev/null 2>&1 || { echo "$raw に画像がありません。先に bundle exec fastlane ios screenshots を実行してください。" >&2; exit 1; }
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

caption() {
  case "$1" in
    *01-Home*)    printf 'YouTubeショートを\nSafariでブロック' ;;
    *02-Presets*) printf 'リールやTikTokも\nワンタップで追加' ;;
    *03-AddRule*) printf 'URLを貼るだけで\n好きなページをブロック' ;;
    *04-Preview*) printf 'ブロックされるかを\nその場で確認' ;;
    *05-Setup*)   printf 'はじめての設定は\nガイドに沿うだけ' ;;
    *)            echo "見出しが決まっていない画像です: $1" >&2; return 1 ;;
  esac
}

for language in "$raw"/*/; do
  language=$(basename "$language")
  # いったん作業用の場所に書き出し、すべて成功してから置き換える（途中で失敗しても前回の画像を残す）。
  mkdir -p "$work/$language"
  for source in "$raw/$language"/*.png; do
    name=$(basename "$source")
    text=$(caption "$name")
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

    magick -size "${width}x${height}" gradient:'#6366F1-#2E1F9C' \
      \( "$source" -resize "${shot_width}x${shot_height}!" -alpha set \
         \( -size "${shot_width}x${shot_height}" xc:black -fill white \
            -draw "roundrectangle 0,0 $((shot_width - 1)),$((shot_height - 1)) ${radius},${radius}" \) \
         -alpha off -compose CopyAlpha -composite \
         \( +clone -background '#0B0A1C' -shadow "45x$((width / 50))+0+$((width / 80))" \) \
         +swap -background none -compose over -layers merge +repage \) \
      -gravity south -geometry "+0+${bottom}" -compose over -composite \
      -font "$font" -fill white -pointsize "$point" -interline-spacing $((point / 4)) \
      -gravity north -annotate "+0+${text_top}" "$text" \
      -alpha off -resize "${width}x${height}!" \
      -strip -define png:exclude-chunks=date,time "$work/$language/$name"
  done
  mkdir -p "$out/$language"
  rm -f "$out/$language"/*.png
  mv "$work/$language"/*.png "$out/$language/"
done

echo "書き出しました: $out"
