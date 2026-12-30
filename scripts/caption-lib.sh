# frame-screenshots.sh と generate-creative-assets.sh が共通で使う関数。
# 文言は Design/captions.tsv にある。

captions=Design/captions.tsv

# 画像を撮る言語と、その画像を使い回す地域違いのロケール。
caption_languages() { awk -F'\t' '!/^#/ && NF >= 4 { print $1 }' "$captions" | sort -u; }
regional_copies() {
  case "$1" in
    en-US) echo "en-GB en-AU en-CA" ;;
    es-ES) echo "es-MX" ;;
    fr-FR) echo "fr-CA" ;;
    pt-BR) echo "pt-PT" ;;
  esac
}

# caption_line <言語> <画像> <行番号 1|2>
caption_line() {
  awk -F'\t' -v l="$1" -v k="$2" -v n="$3" '!/^#/ && $1 == l && $2 == k { print $(2 + n); found = 1 } END { exit !found }' "$captions"
}

# その言語の文字が入っているフォント（fontconfig の名前）。
caption_font() {
  case "$1" in
    ja) echo "Hiragino Sans" ;;
    zh-Hans) echo "PingFang SC" ;;
    zh-Hant) echo "PingFang TC" ;;
    ko) echo "Apple SD Gothic Neo" ;;
    *) echo "Helvetica Neue" ;;
  esac
}

# 文字列のおおよその幅（文字の大きさを 1 とした倍数）。全角は 1、半角は 0.47 と見積もる。
text_width() {
  chars=$(printf '%s' "$1" | LC_ALL=en_US.UTF-8 wc -m | tr -d ' ')
  ascii=$(printf '%s' "$1" | LC_ALL=C tr -cd ' -~' | wc -c | tr -d ' ')
  echo "$chars $ascii" | awk '{ printf "%.2f", $2 * 0.47 + ($1 - $2) }'
}

# fit_size <1 行目> <2 行目> <収めたい幅> <最大の文字サイズ>: 2 行とも幅に収まる文字サイズ。
fit_size() {
  a=$(text_width "$1"); b=$(text_width "$2")
  echo "$a $b $3 $4" | awk '{ w = ($1 > $2) ? $1 : $2; s = $3 / w; if (s > $4) s = $4; printf "%d", s }'
}

xml_escape() { printf '%s' "$1" | sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g'; }
