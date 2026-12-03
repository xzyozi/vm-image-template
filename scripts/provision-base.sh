#!/bin/bash
# =============================================================================
# provision-base.sh — 基盤フェーズ（どの案件でも共通。外部の成果物が不要な部分）
#
#   [1] podman インストール・自動再起動の有効化
#   [2] OS の基本設定（タイムゾーン・ロケール）
#   [3] コンテナネットワーク作成
#
# root で実行される。冪等（再実行しても安全）。
# 案件固有の OS 設定やコンテナは provision-app.sh に書く（このファイルは汎用のまま保つ）。
# =============================================================================
set -eu

log() { echo "[$(date '+%H:%M:%S')] $*"; }
mask_url() { echo "$1" | sed -E 's#(://)[^@/]*@#\1***@#'; }

retry() {
    local max=$1 wait=$2 desc=$3; shift 3
    local n=1
    while [ "$n" -le "$max" ]; do
        if "$@"; then return 0; fi
        if [ "$n" -lt "$max" ]; then
            log "  ⚠ ${desc} 失敗 (${n}/${max}), ${wait}秒後にリトライ..."
            sleep "$wait"
        else
            log "  ✗ ${desc} ${max}回失敗"; return 1
        fi
        n=$((n + 1))
    done
}

# OS の基本設定とネットワーク名。案件では Packer 変数 timezone / locale / network_name で変える
# （ここは渡されなかったときの既定値。汎用部分なので書き換えない）
TIMEZONE="${TIMEZONE:-Asia/Tokyo}"
LOCALE="${LOCALE:-ja_JP.UTF-8}"
NETWORK_NAME="${NETWORK_NAME:-app_net}"

# ---------- Proxy ----------
if [[ -n "${PROVISION_PROXY_URL:-}" ]]; then
    export http_proxy="${PROVISION_PROXY_URL}" https_proxy="${PROVISION_PROXY_URL}"
    export HTTP_PROXY="${PROVISION_PROXY_URL}" HTTPS_PROXY="${PROVISION_PROXY_URL}"
    export no_proxy="${PROVISION_NO_PROXY:-localhost,127.0.0.1}" NO_PROXY="${PROVISION_NO_PROXY:-localhost,127.0.0.1}"
    # dnf は環境変数のプロキシを見ないため明示する（cleanup.sh で削除する）
    if ! grep -q '^proxy=' /etc/dnf/dnf.conf; then
        echo "proxy=${PROVISION_PROXY_URL}" >> /etc/dnf/dnf.conf
    fi
    log "Proxy: $(mask_url "${PROVISION_PROXY_URL}")"
else
    log "Proxy: なし"
fi

# ---------- 社内 CA（SSL 検査のあるプロキシの環境） ----------
# EXTRA_CA_B64 は、証明書（PEM）を base64 の 1 行にした値（Packer 変数 extra_ca_cert から渡る）。
# dnf と podman が証明書エラーにならないよう、最初に信頼ストアへ入れる。配布 VM には残さない（cleanup.sh が消す）
if [[ -n "${EXTRA_CA_B64:-}" ]]; then
    printf '%s' "$EXTRA_CA_B64" | base64 -d > /etc/pki/ca-trust/source/anchors/extra-ca.crt
    if ! grep -q 'BEGIN CERTIFICATE' /etc/pki/ca-trust/source/anchors/extra-ca.crt; then
        rm -f /etc/pki/ca-trust/source/anchors/extra-ca.crt
        echo "ERROR: 社内 CA の証明書（extra_ca_cert）が PEM 形式ではありません" >&2
        exit 1
    fi
    update-ca-trust extract
    log "社内 CA を信頼ストアに追加しました"
fi

# ---------- [1] podman ----------
log "── [1] podman インストール ──"
if command -v podman > /dev/null 2>&1; then
    log "  podman $(podman --version | awk '{print $3}') インストール済み"
else
    retry 3 10 "dnf install podman" dnf install -y --setopt=timeout=120 podman
    log "  podman $(podman --version | awk '{print $3}') インストール完了"
fi
# VM 再起動時に --restart always のコンテナを自動起動する
systemctl is-enabled podman-restart.service > /dev/null 2>&1 || systemctl enable podman-restart.service

# ---------- [2] OS 基本設定 ----------
log "── [2] OS 基本設定 ──"
timedatectl set-timezone "${TIMEZONE}"
if ! localectl status | grep -q "LANG=${LOCALE}"; then
    # 例: ja_JP.UTF-8 → glibc-langpack-ja
    dnf install -y "glibc-langpack-${LOCALE%%_*}" > /dev/null 2>&1 || true
    localectl set-locale "LANG=${LOCALE}"
fi

# ---------- [3] ネットワーク ----------
log "── [3] コンテナネットワーク ──"
podman network exists "${NETWORK_NAME}" 2>/dev/null || podman network create "${NETWORK_NAME}"

# ---------- 結果サマリ（ビルドログで基盤の状態を確認できるようにする） ----------
echo ""
log "================ 基盤フェーズ結果 ================"
log "OS        : $(. /etc/os-release && echo "$PRETTY_NAME")"
log "podman    : $(podman --version)"
log "timezone  : $(timedatectl show -p Timezone --value)"
log "locale    : $(localectl status | grep 'System Locale' | sed 's/^ *//')"
log "restart   : podman-restart.service $(systemctl is-enabled podman-restart.service)"
log "network   :"; podman network ls
log "disk      :"; df -h / | tail -1
