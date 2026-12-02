#!/bin/bash
# =============================================================================
# proxy-env.sh — プロキシ設定を実行環境から拾う（source して使う）
#
# ローカル(WSL)・GitLab Runner・他環境のどこでも、その環境に既にある設定を拾って
# 統一的な値に正規化する。環境ごとの値をリポジトリに固定で書かない。
#
# 優先順位（上が優先）:
#   1. PROXY_URL / NO_PROXY_LIST   … 明示指定（CI/CD 変数 or 手元の export）
#   2. https_proxy → HTTPS_PROXY → http_proxy → HTTP_PROXY
#   3. 何も無ければ空（= プロキシなしの直接接続）
#
# 結果:
#   PROXY_URL        正規化されたプロキシ URL（空ならプロキシ無し）
#   NO_PROXY_LIST    カンマ区切りの除外リスト（localhost,127.0.0.1 は常に含む）
#   http_proxy / https_proxy / no_proxy と大文字版を揃えて export
#     （apt は小文字のみ、一部ツールは大文字のみを見るため両方揃える）
#   PROXY_SOURCE     どの値を採用したか（診断表示用）
# =============================================================================

# 認証情報(user:pass@)を伏せた URL を返す
mask_url() { echo "$1" | sed -E 's#(://)[^@/]*@#\1***@#'; }

resolve_proxy() {
    PROXY_SOURCE="(none)"
    if [[ -n "${PROXY_URL:-}" ]]; then
        PROXY_SOURCE="PROXY_URL"
    else
        local v
        for v in https_proxy HTTPS_PROXY http_proxy HTTP_PROXY; do
            if [[ -n "${!v:-}" ]]; then
                PROXY_URL="${!v}"; PROXY_SOURCE="$v"; break
            fi
        done
    fi
    PROXY_URL="${PROXY_URL:-}"

    # no_proxy: 明示 > 環境変数 > 既定。localhost 系は必ず含める。
    local np="${NO_PROXY_LIST:-${no_proxy:-${NO_PROXY:-}}}"
    case ",$np," in *,localhost,*) ;; *) np="localhost${np:+,$np}" ;; esac
    case ",$np," in *,127.0.0.1,*) ;; *) np="127.0.0.1,$np" ;; esac
    NO_PROXY_LIST="$np"

    if [[ -n "$PROXY_URL" ]]; then
        export http_proxy="$PROXY_URL" https_proxy="$PROXY_URL"
        export HTTP_PROXY="$PROXY_URL" HTTPS_PROXY="$PROXY_URL"
    fi
    export no_proxy="$NO_PROXY_LIST" NO_PROXY="$NO_PROXY_LIST"
    export PROXY_URL NO_PROXY_LIST PROXY_SOURCE
}

resolve_proxy
