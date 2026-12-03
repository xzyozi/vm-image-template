# =============================================================================
# VM イメージビルダー（Packer + QEMU/KVM）
# ローカル(WSL2)で使う。導入内容は scripts/install-builder-deps.sh に集約しており、
# CI（.gitlab-ci.yml）も同じスクリプトを使うため、ローカルと CI で環境がずれない。
# 実行時に --device /dev/kvm が必要（build.sh が付ける）。
# =============================================================================
FROM ubuntu:24.04

# 空なら install-builder-deps.sh の既定値を使う
ARG PACKER_VERSION=

# .cache/extra-ca.crt（社内 CA の証明書）は、EXTRA_CA_CERT があるときだけ build.sh が置く。
# ワイルドカードにしてあるのは、無いときに COPY が失敗しないようにするため
COPY scripts/install-builder-deps.sh .cache/extra-ca.crt* /tmp/
RUN PACKER_VERSION="${PACKER_VERSION}" bash /tmp/install-builder-deps.sh \
 && rm -f /tmp/install-builder-deps.sh /tmp/extra-ca.crt

WORKDIR /work
