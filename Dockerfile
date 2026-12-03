# =============================================================================
# VM イメージビルダー（Packer + QEMU/KVM）
# ローカル(WSL2)で使う。導入内容は scripts/install-builder-deps.sh に集約しており、
# CI（.gitlab-ci.yml）も同じスクリプトを使うため、ローカルと CI で環境がずれない。
# 実行時に --device /dev/kvm が必要（build.sh が付ける）。
# =============================================================================
FROM ubuntu:24.04

# 空なら install-builder-deps.sh の既定値を使う
ARG PACKER_VERSION=

COPY scripts/install-builder-deps.sh /tmp/install-builder-deps.sh
RUN PACKER_VERSION="${PACKER_VERSION}" bash /tmp/install-builder-deps.sh \
 && rm /tmp/install-builder-deps.sh

WORKDIR /work
