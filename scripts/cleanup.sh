#!/bin/bash
# =============================================================================
# cleanup.sh — 配布用クリーンアップ（root で実行。Packer の最後の provisioner）
#
# ビルド環境の痕跡（プロキシ・履歴・ログ・キャッシュ・ホスト固有 ID）を消し、
# 配布先で使うログイン設定を入れる。
# =============================================================================
set -eu
log() { echo "[$(date '+%H:%M:%S')] $*"; }

log "プロキシ設定の削除"
sed -i '/[Hh][Tt][Tt][Pp]_[Pp][Rr][Oo][Xx][Yy]/d; /[Nn][Oo]_[Pp][Rr][Oo][Xx][Yy]/d' /etc/environment 2>/dev/null || true
rm -f /etc/profile.d/proxy.sh
sed -i '/^proxy/d' /etc/dnf/dnf.conf
# provision-app.sh で podman 用のプロキシ drop-in を作った場合の後始末
rm -rf /etc/systemd/system/podman.service.d

log "社内 CA の削除（配布 VM に残さない）"
# provision-base.sh が入れた社内 CA。配布先の VM が、ビルドした側の CA を信頼しないようにする
if [[ -f /etc/pki/ca-trust/source/anchors/extra-ca.crt ]]; then
    rm -f /etc/pki/ca-trust/source/anchors/extra-ca.crt
    update-ca-trust extract
fi

log "履歴・ログ・キャッシュの削除"
rm -f /root/.bash_history /home/*/.bash_history
dnf clean all > /dev/null 2>&1 || true
rm -rf /var/cache/dnf/*
rm -f /var/log/messages-* /var/log/secure-*
: > /var/log/messages
: > /var/log/secure
journalctl --vacuum-time=1s > /dev/null 2>&1 || true

log "配布用ログイン設定"
# VirtualBox 配布では cloud-init のデータソースが無く、鍵/パスワードを注入できない。
# そのため運用用ログイン(ユーザー + パスワード)をイメージに焼き込み、ビルド用パスワードを置き換える。
# ユーザーは Packer 変数 login_user（ベースイメージの標準ユーザー。既定は rocky）。
# パスワードは Packer 変数 login_password（配布先で変更する前提。README.txt に明記する）。
# ユーザー名はパスやコマンドに使うため、形式と、ユーザーがいることを先に確認する
VM_LOGIN_USER="${VM_LOGIN_USER:?VM_LOGIN_USER 未設定}"
[[ "$VM_LOGIN_USER" =~ ^[a-z_][a-z0-9_-]*$ ]] || { echo "ERROR: VM_LOGIN_USER は英小文字・数字・_・- だけにしてください: $VM_LOGIN_USER" >&2; exit 1; }
login_home=$(getent passwd "$VM_LOGIN_USER" | cut -d: -f6)
[[ -n "$login_home" ]] || { echo "ERROR: ユーザー $VM_LOGIN_USER がありません。ベースイメージの標準ユーザーと、login_user を合わせてください" >&2; exit 1; }
echo "${VM_LOGIN_USER}:${VM_LOGIN_PASSWORD:?VM_LOGIN_PASSWORD 未設定}" | chpasswd
mkdir -p /etc/ssh/sshd_config.d
cat > /etc/ssh/sshd_config.d/00-password-auth.conf << 'EOF2'
PasswordAuthentication yes
EOF2
rm -f "${login_home}/.ssh/authorized_keys"
# 配布先で SSH ホスト鍵を再生成させる（sshd-keygen が起動時に生成する）
rm -f /etc/ssh/ssh_host_*
# cloud-init 無効化（データソース探索で起動が遅くなるのを防ぐ）
cloud-init clean --logs > /dev/null 2>&1 || true
touch /etc/cloud/cloud-init.disabled

log "machine-id 初期化（配布先の初回起動で再生成される）"
: > /etc/machine-id

log "空き領域の TRIM / ゼロ埋め（qcow2 圧縮効率向上）"
sync
fstrim -av 2>/dev/null || {
    dd if=/dev/zero of=/zero.fill bs=1M 2>/dev/null || true
    rm -f /zero.fill
}
sync
log "クリーンアップ完了"
