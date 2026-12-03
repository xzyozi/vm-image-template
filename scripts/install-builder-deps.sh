#!/bin/bash
# =============================================================================
# install-builder-deps.sh — ビルダー環境（packer + qemu + xorriso + zip）を導入する
#
# Dockerfile（ローカル）と .gitlab-ci.yml（CI）の両方から呼ぶ。導入するものと
# バージョンはここだけで管理する（ローカルと CI で環境がずれないようにする）。
#
# 前提: Ubuntu / Debian 系、root 権限。プロキシは呼び出し側で export 済み。
# =============================================================================
set -eu

# Packer のバージョンの既定値。案件で変えるときは、project.env の PACKER_VERSION で上書きする
# （このファイルは編集しない）。更新時は https://releases.hashicorp.com/packer/ で確認する
PACKER_VERSION="${PACKER_VERSION:-1.16.2}"

export DEBIAN_FRONTEND=noninteractive
# qemu-system-x86 : ビルド用 VM の実行
# qemu-utils      : qemu-img（ディスク変換・圧縮）
# xorriso         : cloud-init seed(cidata ISO) の生成（Packer の cd_files が使う）
# zip             : 配布物の zip 化（make-dist.sh）
apt-get update -qq
apt-get install -y -qq --no-install-recommends \
    qemu-system-x86 qemu-utils xorriso zip \
    ca-certificates curl unzip openssh-client
rm -rf /var/lib/apt/lists/*

# 社内 CA（SSL 検査のあるプロキシの環境）。ca-certificates を入れた後、HashiCorp などへ TLS で接続する前に入れる。
#   CI           : 環境変数 EXTRA_CA_CERT（CI/CD 変数の File 型。PEM ファイルのパス）
#   Docker ビルド: build.sh が .cache/extra-ca.crt に写し、Dockerfile が /tmp/extra-ca.crt に置く
ca="${EXTRA_CA_CERT:-}"
if [[ -z "$ca" && -f /tmp/extra-ca.crt ]]; then ca=/tmp/extra-ca.crt; fi
if [[ -n "$ca" ]]; then
    [[ -r "$ca" ]] || { echo "ERROR: EXTRA_CA_CERT のファイルを読めません: $ca" >&2; exit 1; }
    install -m 0644 "$ca" /usr/local/share/ca-certificates/extra-ca.crt
    update-ca-certificates
fi

# Packer 本体。公式の SHA256SUMS と照合してから展開する
base="https://releases.hashicorp.com/packer/${PACKER_VERSION}"
zip="packer_${PACKER_VERSION}_linux_amd64.zip"
sums="packer_${PACKER_VERSION}_SHA256SUMS"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
curl -fsSL -o "$tmp/$zip"  "$base/$zip"
curl -fsSL -o "$tmp/$sums" "$base/$sums"
( cd "$tmp" && grep " ${zip}\$" "$sums" | sha256sum -c - )
unzip -q -o "$tmp/$zip" -d /usr/local/bin
packer version
