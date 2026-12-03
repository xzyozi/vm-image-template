#!/bin/bash
# =============================================================================
# build.sh — Docker ビルダー内で Packer / 配布物作成を実行する（ローカル用の入口）
#
# 使い方:
#   ./build.sh build      # VM イメージをビルド → output/*.qcow2
#   ./build.sh dist       # output/ の qcow2 から VirtualBox 配布物を作成 → dist/
#   ./build.sh validate   # packer validate のみ
#   ./build.sh image      # ビルダー Docker イメージの作成のみ
#   ./build.sh kvmcheck   # KVM がコンテナ内から使えるか確認
#   ./build.sh netcheck   # 必要な外部サイトへ（ビルダー内から）到達できるか診断
#
# 環境変数:
#   プロキシ     : scripts/proxy-env.sh が実行環境にある設定を自動で拾う
#   ACCELERATOR  : kvm(既定) / tcg（KVM 無し。極端に遅い）
#   NEED_GB      : ディスク残量チェックの必要量(GB)。FORCE=1 で不足時も続行
#   PACKER_LOG   : 1 で Packer の詳細ログ
#   PKR_VAR_*    : Packer 変数の上書き（例: PKR_VAR_cpus=8）。すべてコンテナへ引き継ぐ
#
# CI（.gitlab-ci.yml）は Docker を使わず、同じスクリプト群を直接呼ぶ。
# =============================================================================
set -eu
cd "$(dirname "$0")"

# TEMPLATE: ビルダーイメージ名（同じホストで複数の案件を扱うなら案件名を付ける）
BUILDER_IMAGE="${BUILDER_IMAGE:-vm-builder:local}"

. scripts/hostdisk.sh    # 実ディスク残量の確認（WSL では C: を見る）
. scripts/proxy-env.sh   # PROXY_URL / NO_PROXY_LIST を実行環境の変数から解決
ACCELERATOR="${ACCELERATOR:-kvm}"
CMD="${1:-build}"

# Packer 変数は環境変数（PKR_VAR_*）で渡す。プロキシの値をコマンドライン（ps で見える）に出さないため
export PKR_VAR_proxy_url="$PROXY_URL" PKR_VAR_no_proxy="$NO_PROXY_LIST" PKR_VAR_accelerator="$ACCELERATOR"

docker build -t "$BUILDER_IMAGE" \
    --build-arg http_proxy --build-arg https_proxy --build-arg no_proxy .
[[ "$CMD" == "image" ]] && exit 0

# -e 変数名 だけを書くと、値はこのシェルの環境から引き継がれる（値がコマンドラインに出ない）
RUN=(docker run --rm
     -v "$PWD:/work" -w /work
     -e PACKER_CACHE_DIR=/work/.cache/packer
     -e PACKER_PLUGIN_PATH=/work/.cache/plugins
     -e PACKER_LOG="${PACKER_LOG:-0}"
     -e http_proxy -e https_proxy -e HTTP_PROXY -e HTTPS_PROXY -e no_proxy -e NO_PROXY
     -e PROXY_URL -e NO_PROXY_LIST
     -e DIST_NAME -e SUMMARY_ONLY -e ALLOW_TEMPLATE_MARKERS)
# Packer 変数（PKR_VAR_*）はホストにあるものをすべて引き継ぐ。CI と同じく、export するだけで
# packer/rocky8.pkr.hcl の既定値を上書きできるようにするため（例: PKR_VAR_login_password）
while IFS= read -r v; do RUN+=(-e "$v"); done < <(compgen -e | grep '^PKR_VAR_')

# コンテナ内は root で動くため、作ったファイルの所有者をホストのユーザーに戻す
chown_cmd() { echo "chown -R $(id -u):$(id -g) $* 2>/dev/null || true"; }

KVM=()
[[ "$ACCELERATOR" == "kvm" ]] && KVM=(--device /dev/kvm)

case "$CMD" in
  netcheck)
    "${RUN[@]}" "$BUILDER_IMAGE" bash scripts/net-check.sh
    ;;
  kvmcheck)
    "${RUN[@]}" --device /dev/kvm "$BUILDER_IMAGE" bash -c 'ls -l /dev/kvm && qemu-system-x86_64 -accel help'
    ;;
  validate)
    "${RUN[@]}" "$BUILDER_IMAGE" bash -c "packer init packer && packer validate -var output_directory=/tmp/validate-out packer"
    ;;
  build)
    check_host_disk "${NEED_GB:-10}" "packer build（アプリ部分を有効にした場合は入力ファイルと VM の容量を足す）" || exit 1
    rm -rf output
    "${RUN[@]}" ${KVM[@]+"${KVM[@]}"} "$BUILDER_IMAGE" \
        bash -c "packer init packer && packer build -force packer; rc=\$?; $(chown_cmd output .cache); exit \$rc"
    ls -lh output
    ;;
  dist)
    check_host_disk "${NEED_GB:-6}" "dist（VDI + zip）" || exit 1
    "${RUN[@]}" "$BUILDER_IMAGE" \
        bash -c "bash scripts/make-dist.sh; rc=\$?; $(chown_cmd dist); exit \$rc"
    ;;
  *) echo "unknown: $CMD（build / dist / validate / image / kvmcheck / netcheck）"; exit 1 ;;
esac
