#!/bin/bash
# =============================================================================
# fetch-s3.sh — アプリフェーズの入力ファイルを S3 から files/ に取得する（任意・手動実行用）
#
# 認証は実行環境に任せる（値をここに書かない）:
#   ローカル: AWS_PROFILE=<プロファイル名>（SSO なら事前に aws sso login）
#   CI      : AWS_ACCESS_KEY_ID / AWS_SECRET_ACCESS_KEY を CI/CD 変数（Masked/Protected）で渡す
#
# 使い方: S3_BUCKET=<バケット> S3_PREFIX=<プレフィックス> ./scripts/fetch-s3.sh
# AWS 環境の「読み取り」のみ。S3 への書き込みはしない。
# =============================================================================
set -eu

S3_BUCKET="${S3_BUCKET:?S3_BUCKET を指定してください}"
S3_PREFIX="${S3_PREFIX:?S3_PREFIX を指定してください}"
AWS_REGION="${AWS_REGION:-ap-northeast-1}"

# TEMPLATE: 取得するファイル。名前が固定のものは FILES、日付付きなどは INCLUDE_PATTERNS（sync で取得）
FILES=(app_image.tar)
INCLUDE_PATTERNS=()

AWS_PROFILE_OPT=()
[[ -n "${AWS_PROFILE:-}" ]] && AWS_PROFILE_OPT=(--profile "${AWS_PROFILE}")

DEST="$(cd "$(dirname "$0")/.." && pwd)/files"
mkdir -p "$DEST"

for f in "${FILES[@]}"; do
    aws s3 cp "s3://${S3_BUCKET}/${S3_PREFIX}/${f}" "${DEST}/${f}" \
        --region "${AWS_REGION}" ${AWS_PROFILE_OPT[@]+"${AWS_PROFILE_OPT[@]}"}
done
for p in ${INCLUDE_PATTERNS[@]+"${INCLUDE_PATTERNS[@]}"}; do
    aws s3 sync "s3://${S3_BUCKET}/${S3_PREFIX}/" "${DEST}/" \
        --exclude '*' --include "$p" \
        --region "${AWS_REGION}" ${AWS_PROFILE_OPT[@]+"${AWS_PROFILE_OPT[@]}"}
done

ls -lh "$DEST"
