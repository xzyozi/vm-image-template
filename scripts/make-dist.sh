#!/bin/bash
# =============================================================================
# make-dist.sh — qcow2 から VirtualBox 向け配布物（VDI + スクリプト → zip）を作る
#
# 必要なコマンド: qemu-img, zip, sha256sum, sed（ビルダー / CI ジョブ内にある前提）
# ローカル: ./build.sh dist（Docker ビルダー内でこれを実行） / CI: build-image ジョブから直接実行
#
#   入力: output/*.qcow2（SRC で指定可）, dist-src/*
#   出力: dist/vm.vdi, dist/<DIST_NAME>-virtualbox.zip, dist/SHA256SUMS ほか
#
# 環境変数:
#   DIST_NAME               zip の名前の先頭部分（既定: project.env の PROJECT_NAME）
#   SUMMARY_ONLY=1          既にある成果物のサイズ表示だけを行う
#   PKR_VAR_login_password  配布 VM の初期パスワード。dist-src/ の @@LOGIN_PASSWORD@@ をこの値に置き換える
#                           （イメージに焼き込んだ値と同じ値を渡す。値はファイルに書かず、表示もしない）
#   ALLOW_TEMPLATE_MARKERS=1 dist-src/ に雛形マーカーが残っていても続行する（雛形自体の動作確認用）。
#                           初期パスワードが未設定のときも、目印を置き換えずに続行する
# =============================================================================
set -eu
cd "$(dirname "$0")/.."

# 案件ごとの値（project.env）を読み込む。配布 zip の名前（DIST_NAME）は案件名から決まる
. scripts/project-env.sh
DIST="${DIST:-dist}"
ZIP_NAME="${DIST_NAME}-virtualbox.zip"
VDI_NAME="vm.vdi"   # dist-src/vm.ps1 の既定値と揃える
PW_TOKEN='@@LOGIN_PASSWORD@@'   # dist-src/README.txt などに書く、初期パスワードの目印

if [[ -z "${SRC:-}" ]]; then
    SRC=$(find output -maxdepth 1 -name '*.qcow2' 2>/dev/null | head -1)
fi

human() { numfmt --to=iec-i --suffix=B --format='%.2f' "$1"; }
fsize() { stat -c %s "$1"; }
log()   { echo "[$(date '+%H:%M:%S')] $*"; }

# ---------- サイズサマリ ----------
summary() {
    local q v z vsize
    q=$(fsize "$SRC"); v=$(fsize "$DIST/$VDI_NAME"); z=$(fsize "$DIST/$ZIP_NAME")
    # "virtual size: 60 GiB (64424509440 bytes)" からバイト数を取り出す
    vsize=$(qemu-img info "$SRC" | sed -n 's/^virtual size:.*(\([0-9]*\) bytes).*/\1/p')
    echo ""
    echo "================================================================"
    echo " 成果物サイズ"
    echo "================================================================"
    printf "  %-34s %12s\n" "qcow2（圧縮済み、Packer 出力）"   "$(human "$q")"
    printf "  %-34s %12s\n" "VDI（zip 前、利用者の展開後相当）" "$(human "$v")"
    printf "  %-34s %12s   <= 配布する zip\n" "$ZIP_NAME" "$(human "$z")"
    [[ -n "$vsize" ]] && printf "  %-34s %12s\n" "仮想ディスク容量（論理）" "$(human "$vsize")"
    awk -v v="$v" -v z="$z" 'BEGIN {
        g = 1024 * 1024 * 1024
        printf "  zip 圧縮率: %.1f%%  (VDI %.2f GiB -> zip %.2f GiB)\n", z / v * 100, v / g, z / g
        printf "  利用者の導入時ピーク目安: 約 %.0f GiB（zip + 展開した VDI + VM フォルダへのクローン）\n", (z + v * 2) / g
    }'
    echo ""
    ls -lh "$DIST"
    log "FS 空き（終了時）: $(df -h --output=avail . | tail -1 | tr -d ' ')"
}

[[ -n "$SRC" && -f "$SRC" ]] || { echo "ERROR: qcow2 がありません（output/*.qcow2）。先に packer build を実行してください"; exit 1; }

if [[ "${SUMMARY_ONLY:-0}" == "1" ]]; then summary; exit 0; fi

command -v qemu-img > /dev/null || { echo "ERROR: qemu-img がありません"; exit 1; }
command -v zip      > /dev/null || { echo "ERROR: zip がありません"; exit 1; }

# ---------- [0] 雛形の埋め忘れ確認 ----------
# パターンを [:] と書くのは、この行自体が雛形マーカーの一覧（grep）に出ないようにするため
if grep -n 'TEMPLATE[:]' dist-src/*; then
    if [[ "${ALLOW_TEMPLATE_MARKERS:-0}" == "1" ]]; then
        echo "WARNING: dist-src/ に雛形マーカーが残っています（ALLOW_TEMPLATE_MARKERS=1 のため続行）"
    else
        echo "ERROR: dist-src/ に雛形マーカー（上記）が残っています。案件向けに埋めてから実行してください"
        echo "       （雛形自体の動作確認なら ALLOW_TEMPLATE_MARKERS=1）"
        exit 1
    fi
fi

# ---------- [0] 案件設定との食い違い確認 ----------
# project.env の値と、dist-src/・cloud-init に書いた値が一致しているか（案件名・配布 VM の資源・ポート）。
# 食い違いは配布後まで気づけないため、ここで止める。確認する組は scripts/check-project.sh の冒頭を参照
if ! bash scripts/check-project.sh; then
    echo "ERROR: project.env と dist-src/・cloud-init の値が食い違っています。上の NG を直してから実行してください"
    exit 1
fi

# ---------- [0] 初期パスワードの確認 ----------
# 初期パスワードは認証情報なので、ファイルには書かない。dist-src/ には目印（@@LOGIN_PASSWORD@@）を書き、
# 配布物を作るときに、環境変数 PKR_VAR_login_password の値へ置き換える。
# この値が、イメージに焼き込んだ値（packer build に渡した値）と同じかは、ここからは確認できない
if grep -qF "$PW_TOKEN" dist-src/*; then
    if [[ -z "${PKR_VAR_login_password:-}" ]]; then
        if [[ "${ALLOW_TEMPLATE_MARKERS:-0}" == "1" ]]; then
            echo "WARNING: PKR_VAR_login_password が未設定のため、${PW_TOKEN} をそのまま残します（ALLOW_TEMPLATE_MARKERS=1 のため続行）"
        else
            echo "ERROR: dist-src/ の初期パスワードの目印（${PW_TOKEN}）を置き換える PKR_VAR_login_password が未設定です"
            echo "       イメージに焼き込んだ値と同じ値を、環境変数で渡してください（ファイルには書きません）"
            exit 1
        fi
    elif [[ "$PKR_VAR_login_password" == *$'\n'* ]]; then
        echo "ERROR: PKR_VAR_login_password に改行が含まれています"
        exit 1
    fi
fi

echo "================================================================"
echo " 配布物ビルド（VDI 変換 → zip 化）  入力: $SRC"
echo "================================================================"
log "FS 空き（開始時）: $(df -h --output=avail . | tail -1 | tr -d ' ')  ※WSL では論理値。実ディスク残量は build.sh の [disk] 行を参照"

rm -rf "$DIST" && mkdir -p "$DIST"

# ---------- Windows 向けの文字コード・改行へ変換してコピー ----------
# リポジトリ内は UTF-8（BOM なし）・LF で管理し、配布物にするときだけ変換する。
#   .ps1 / .txt : UTF-8 BOM 付き + CRLF（Windows PowerShell 5.1 は BOM が無いと日本語を誤読する）
#   .bat        : CRLF のみ（BOM を付けると cmd.exe が 1 行目を誤読する。日本語は書かない）
#
# 初期パスワードの目印は、ここで値に置き換える。値は awk へ環境変数で渡す（コマンドラインに出さない）。
# 文字列として置換するため、/ & \ などの記号が入っていても壊れない
subst_password() {
    TOKEN="$PW_TOKEN" VALUE="$PKR_VAR_login_password" awk '
        BEGIN { tok = ENVIRON["TOKEN"]; val = ENVIRON["VALUE"] }
        { out = ""; line = $0
          while ((i = index(line, tok)) > 0) { out = out substr(line, 1, i - 1) val; line = substr(line, i + length(tok)) }
          print out line }' "$1"
}
to_windows() {
    local src="$1" dst="$2" bom="$3"
    {
        if [[ "$bom" == "1" ]]; then printf '\xEF\xBB\xBF'; fi
        if [[ -n "${PKR_VAR_login_password:-}" ]] && grep -qF "$PW_TOKEN" "$src"; then
            subst_password "$src" | sed '1s/^\xEF\xBB\xBF//; s/\r$//; s/$/\r/'
            log "      $(basename "$src"): 初期パスワードの目印を置き換えました（値は表示しません）" >&2
        else
            sed '1s/^\xEF\xBB\xBF//; s/\r$//; s/$/\r/' "$src"
        fi
    } > "$dst"
}
for f in dist-src/*; do
    name=$(basename "$f")
    case "$name" in
        *.ps1|*.txt) to_windows "$f" "$DIST/$name" 1 ;;
        *.bat)
            if LC_ALL=C grep -q $'[\x80-\xff]' "$f"; then
                echo "ERROR: $f に ASCII 以外の文字があります（.bat は日本語を書かない）"; exit 1
            fi
            to_windows "$f" "$DIST/$name" 0 ;;
        *) cp "$f" "$DIST/$name" ;;
    esac
done
FILES="$VDI_NAME $(cd dist-src && ls)"

# ---------- [1] qcow2 → VDI ----------
log "[1/3] qcow2 → VDI 変換"
t0=$(date +%s)
qemu-img convert -f qcow2 -O vdi "$SRC" "$DIST/$VDI_NAME"
log "      完了 ($(( $(date +%s) - t0 ))秒)"

# ---------- [2] チェックサム ----------
log "[2/3] SHA256SUMS 作成"
# shellcheck disable=SC2086  # FILES は空白区切りのファイル名一覧（空白を含む名前は使わない）
( cd "$DIST" && sha256sum $FILES > SHA256SUMS )

# ---------- [3] zip ----------
log "[3/3] zip 圧縮（-9。数分かかる）"
t0=$(date +%s)
# shellcheck disable=SC2086
( cd "$DIST" && zip -q -9 "$ZIP_NAME" $FILES SHA256SUMS )
log "      完了 ($(( $(date +%s) - t0 ))秒)"

summary
