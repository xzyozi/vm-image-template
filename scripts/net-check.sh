#!/bin/bash
# =============================================================================
# net-check.sh — ビルドに必要な外部サイトへの到達性を診断する
#
# ローカルでも CI でも「実際にビルドが動く場所（ビルダーコンテナ内）」で実行する。
# 失敗した場合、原因（プロキシ/DNS/接続/証明書）を分類して表示する。
#
# 終了コード: 0=必須がすべて到達可 / 1=必須に到達不可あり
# =============================================================================
set -u
cd "$(dirname "$0")"
# shellcheck source=proxy-env.sh
. ./proxy-env.sh
# project.env の PKR_VAR_base_image_url などを、ビルドと同じように反映する（下のベースイメージの確認先）
# shellcheck source=project-env.sh
. ./project-env.sh || exit 1

echo "================================================================"
echo " ネットワーク診断  $(date '+%Y-%m-%d %H:%M:%S')  host=$(hostname)"
echo "================================================================"
echo " 採用したプロキシ : $(mask_url "${PROXY_URL:-}")  (取得元: ${PROXY_SOURCE})"
echo " no_proxy         : ${NO_PROXY_LIST}"
echo " 環境変数の有無   :"
for v in http_proxy https_proxy HTTP_PROXY HTTPS_PROXY no_proxy NO_PROXY PROXY_URL; do
    if [[ -n "${!v:-}" ]]; then echo "   $v = $(mask_url "${!v}")"; else echo "   $v = (未設定)"; fi
done
echo ""

# ベースイメージの取得先は、実際にビルドで使う URL から求める（差し替えても確認先がずれないようにする）
#   PKR_VAR_base_image_url → packer/rocky8.pkr.hcl の base_image_url の既定値 の順。
#   ファイル本体（GB 単位）を取得しないよう、置き場所のディレクトリに接続する
base_image_url="${PKR_VAR_base_image_url:-$(sed -n '/^variable "base_image_url"/,/^}/s/^ *default *= *"\(.*\)".*/\1/p' ../packer/rocky8.pkr.hcl 2>/dev/null)}"
BASE_IMAGE_DIR="${base_image_url%/*}/"
[[ -n "$base_image_url" ]] || BASE_IMAGE_DIR="https://dl.rockylinux.org/pub/rocky/8/images/x86_64/"

# TEMPLATE: 確認する外部サイト。書式は「名前|URL|必須(1)/任意(0)|用途」。
#           ゲストの dnf のミラーやコンテナレジストリを変えたら、ここも合わせる
CHECKS=(
  "Ubuntu apt|http://archive.ubuntu.com/ubuntu/|1|ビルダーの qemu 等の導入"
  "HashiCorp|https://releases.hashicorp.com/packer/|1|Packer 本体の取得"
  "GitHub|https://github.com/hashicorp/packer-plugin-qemu|1|packer init（qemu プラグイン）"
  "GitHub API|https://api.github.com/|1|packer init（バージョン解決）"
  "Base image|${BASE_IMAGE_DIR}|1|ベース qcow2 のダウンロード"
  "Rocky mirrors|https://mirrors.rockylinux.org/mirrorlist?arch=x86_64&repo=BaseOS-8|1|VM 内 dnf（podman 導入）"
  "Docker Hub|https://registry-1.docker.io/v2/|0|コンテナイメージ pull（401 は到達 OK）"
  "Docker auth|https://auth.docker.io/token?service=registry.docker.io|0|同上（認証トークン）"
  "Docker CDN|https://production.cloudflare.docker.com/|0|同上（レイヤー配信）"
)

fail_required=0
errfile=$(mktemp)
printf " %-14s %-6s %-9s %s\n" "対象" "結果" "HTTP" "詳細"
printf " %-14s %-6s %-9s %s\n" "--------------" "------" "---------" "----------------------------"
for c in "${CHECKS[@]}"; do
    IFS='|' read -r name url req purpose <<< "$c"
    code=$(curl -sS -o /dev/null -w '%{http_code}' --connect-timeout 8 --max-time 20 "$url" 2> "$errfile")
    rc=$?
    err=$(tr -d '\n' < "$errfile" | cut -c1-110)
    if [[ $rc -eq 0 && "$code" != "000" ]]; then
        printf " %-14s %-6s %-9s %s\n" "$name" "OK" "$code" "$purpose"
    else
        # curl の終了コードで原因を分類
        case $rc in
            5)       why="プロキシ名を解決できない（プロキシのホスト名が誤り/DNS）" ;;
            6)       why="DNS 解決失敗（プロキシ無しで外部名を引けない可能性）" ;;
            7|28)    why="接続できない/タイムアウト（FW でブロック、プロキシが必要）" ;;
            35|51|58|60|77|83) why="TLS 証明書エラー（社内の SSL 検査。CA の追加が必要な可能性）" ;;
            56)      why="接続が切断された（プロキシが拒否した可能性）" ;;
            *)       why="curl exit=$rc" ;;
        esac
        mark="NG"; [[ "$req" == "0" ]] && mark="NG(任意)"
        printf " %-14s %-6s %-9s %s\n" "$name" "$mark" "$code" "$why"
        printf " %-14s %-6s %-9s   用途: %s\n" "" "" "" "$purpose"
        [[ -n "$err" ]] && printf " %-14s %-6s %-9s   curl: %s\n" "" "" "" "$err"
        [[ "$req" == "1" ]] && fail_required=1
    fi
done
rm -f "$errfile"

echo ""
if [[ $fail_required -eq 0 ]]; then
    echo " 結果: 必須サイトにすべて到達できます。"
else
    echo " 結果: 到達できない必須サイトがあります。"
    echo "   - プロキシが必要: CI/CD 変数 PROXY_URL（と任意で NO_PROXY_LIST）を設定してください。"
    echo "   - 証明書エラー  : プロキシ/FW が TLS を検査しています。社内 CA の証明書（PEM）を、環境変数 EXTRA_CA_CERT"
    echo "                     （CI では File 型の CI/CD 変数）で渡してください。ビルダーとビルド用 VM に入ります。"
    echo "   - 内部ミラー    : 代替ミラーがある場合は packer 変数 base_image_url 等で差し替えます。"
fi
exit $fail_required
