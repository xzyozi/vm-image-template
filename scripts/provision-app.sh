#!/bin/bash
# =============================================================================
# provision-app.sh — アプリフェーズ（案件固有）
#
# 既定では Packer から呼ばれない（packer/rocky8.pkr.hcl のコメントアウト部分を参照）。
# 前提: provision-base.sh 実行済み（podman、コンテナネットワーク）。root で実行される。
#
# 書き方の約束（docs/PRINCIPLES.md）:
#   - 冪等にする。作る前に必ず「既にあるか」を確認する
#   - 成否は終了コードだけでなく、結果の状態で判定する（例: DB のスキーマが作られたか）
#   - 判明したノウハウ（必須の起動オプションなど）は、理由と一緒にここへコメントで残す
#   - 大きな入力ファイルは使い終わったら消す（イメージを小さくする）
#
# 検討事項: ビルド中にコンテナを起動すると、DB やログなどの実行状態がイメージに残る。
#   配布してよいか、起動確認だけして停止し初回起動を配布先で行うかを案件ごとに決める。
# =============================================================================
set -eu

log() { echo "[$(date '+%H:%M:%S')] $*"; }

# TEMPLATE: 実装したらこの2行を消す（未実装のまま有効化したビルドを止めるため）
log "  ✗ provision-app.sh は未実装です（雛形のまま）"
exit 1

# TEMPLATE: 以下は構成の見本。案件に合わせて書き換える
SHARED_DIR="/mnt/shared_files"
NETWORK_NAME="${NETWORK_NAME:-app_net}"   # Packer 変数 network_name から渡される
APP_CONTAINER="app"
APP_IMAGE="localhost/app:latest"
APP_TAR="${SHARED_DIR}/app_image.tar"

# ---------- [1] 入力ファイル確認 ----------
log "── [1] 入力ファイル確認 ──"
for f in "$APP_TAR"; do
    [[ -f "$f" ]] || { log "  ✗ $f が見つかりません"; ls -la "${SHARED_DIR}/"; exit 1; }
done

# ---------- [2] 案件固有の OS 設定（必要な場合だけ） ----------
# 例: リアルタイム優先度とメモリロックを無制限にする
# if ! grep -q "rtprio" /etc/security/limits.conf; then
#     printf '%s\n' '*  hard  rtprio  unlimited' '*  soft  rtprio  unlimited' >> /etc/security/limits.conf
# fi

# ---------- [3] イメージ load ----------
log "── [3] イメージ load ──"
if ! podman image exists "${APP_IMAGE}" 2>/dev/null; then
    podman load -i "$APP_TAR"
    podman image exists "${APP_IMAGE}"
fi
rm -f "$APP_TAR"   # ディスク節約（load 後は不要）

# ---------- [4] コンテナ生成 ----------
log "── [4] コンテナ生成 ──"
if ! podman container exists "${APP_CONTAINER}" 2>/dev/null; then
    # ポートは dist-src/vm.ps1 の $PortDefs（GuestPort）と揃える
    podman run -d --restart always \
        --name "${APP_CONTAINER}" \
        --net "${NETWORK_NAME}" \
        -p 8080:80 \
        "${APP_IMAGE}"
fi

# ---------- [5] 起動確認（プロセスやポートなど、動いていると言える状態で判定する） ----------
log "起動待機（最大120秒）..."
for i in $(seq 1 24); do
    if curl -fsS -o /dev/null http://127.0.0.1:8080/; then
        log "  ✓ 応答あり ($((i*5))秒)"; break
    fi
    sleep 5
    [[ $i -lt 24 ]] || { log "  ✗ 起動しませんでした"; podman logs --tail 20 "${APP_CONTAINER}"; exit 1; }
done
podman ps --format "table {{.Names}}\t{{.Status}}\t{{.Ports}}"
