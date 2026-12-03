#!/bin/bash
# =============================================================================
# project-env.sh — 案件ごとの値（project.env）を読み込む（source して使う）
#
# build.sh、.gitlab-ci.yml、make-dist.sh、net-check.sh、check-project.sh が共通で使う。
# ローカルと CI で同じ読み込み方になるよう、proxy-env.sh と同じく部品にしてある。
#
# 規則:
#   1. 環境変数が（空でなく）先に設定されていれば、project.env の値より優先する。
#      CI/CD 変数や、PKR_VAR_cpus=8 ./build.sh build のような手元の指定で上書きするため。
#   2. project.env の値は export する。PKR_VAR_* は、そのまま Packer に届く。
#   3. 案件名から、次の値の既定を導く（個別に指定されていればそちらを使う）。
#        PKR_VAR_image_name = <案件名>-base.qcow2
#        DIST_NAME          = <案件名>
#        BUILDER_IMAGE      = <案件名>-builder:local
#      ログインユーザー PKR_VAR_login_user は、無ければ rocky にする（形式を確認する）。
#   5. 環境変数 EXTRA_CA_CERT（社内 CA の証明書 PEM のパス）があれば、中身を確認し、
#      Packer 変数 extra_ca_cert（PKR_VAR_extra_ca_cert）にも同じパスを渡す。
#   4. 認証情報らしい名前（PASSWORD、SECRET、TOKEN など）が project.env に書かれていたら止める。
#
# 使い方: . scripts/project-env.sh
#         失敗すると、理由を標準エラーに出して 1 を返す（set -e の呼び出し元はそこで止まる）。
# 環境変数: PROJECT_ENV_FILE … 読み込むファイル（既定: リポジトリ直下の project.env）
# =============================================================================

load_project_env() {
    local root file name restore_a=0
    local -a names=()
    local -A preset=()

    root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
    file="${PROJECT_ENV_FILE:-$root/project.env}"
    if [[ ! -f "$file" ]]; then
        echo "ERROR: 案件ごとの値を書くファイルがありません: $file" >&2
        return 1
    fi
    if grep -q $'\r' "$file"; then
        echo "ERROR: $file の改行が CRLF です。LF にしてください（.gitattributes で固定しています）" >&2
        return 1
    fi

    # project.env に書かれた変数の名前（コメント行は含まない）
    while IFS= read -r name; do names+=("$name"); done < <(
        sed -n 's/^[[:space:]]*\(export[[:space:]][[:space:]]*\)\{0,1\}\([A-Za-z_][A-Za-z0-9_]*\)=.*/\2/p' "$file")

    for name in ${names[@]+"${names[@]}"}; do
        case "${name^^}" in
            *PASSWORD*|*PASSWD*|*SECRET*|*TOKEN*|*ACCESS_KEY*|*PRIVATE_KEY*)
                echo "ERROR: $file に認証情報らしい名前 $name があります。認証情報はファイルに書かず、環境変数か CI/CD 変数で渡してください" >&2
                return 1 ;;
        esac
        # 環境変数で先に決まっている値は、あとで元に戻す（ファイルの値で上書きしない）
        if [[ -n "${!name:-}" ]]; then preset[$name]="${!name}"; fi
    done

    if [[ $- == *a* ]]; then restore_a=1; fi
    set -a
    # shellcheck disable=SC1090
    . "$file"
    if [[ "$restore_a" == "0" ]]; then set +a; fi
    for name in "${!preset[@]}"; do export "$name=${preset[$name]}"; done

    if [[ -z "${PROJECT_NAME:-}" ]]; then
        echo "ERROR: $file に PROJECT_NAME がありません（案件名。例: PROJECT_NAME=app-vm）" >&2
        return 1
    fi
    if [[ ! "$PROJECT_NAME" =~ ^[a-z0-9][a-z0-9._-]*$ ]]; then
        echo "ERROR: PROJECT_NAME は英小文字・数字・. _ - だけにしてください（Docker のイメージ名にも使うため）: $PROJECT_NAME" >&2
        return 1
    fi

    # 配布 VM のログインユーザー（Packer 変数 login_user）。cleanup.sh でパスやコマンドに使うため、形式を確認する
    export PKR_VAR_login_user="${PKR_VAR_login_user:-rocky}"   # 既定は packer/rocky8.pkr.hcl の login_user と同じ
    if [[ ! "$PKR_VAR_login_user" =~ ^[a-z_][a-z0-9_-]*$ ]]; then
        echo "ERROR: login_user（PKR_VAR_login_user）は英小文字・数字・_・- だけにしてください: $PKR_VAR_login_user" >&2
        return 1
    fi

    # 社内 CA（SSL 検査のあるプロキシの環境）。EXTRA_CA_CERT は、証明書（PEM）ファイルのパス。
    # 環境変数か CI/CD 変数で渡す（環境ごとに違うため project.env には書かない）。Packer 変数 extra_ca_cert にも渡す。
    # 秘密鍵が混ざっていたら、ビルダーや配布イメージへ入るのを防ぐため止める
    if [[ -n "${EXTRA_CA_CERT:-}" ]]; then
        if [[ ! -r "$EXTRA_CA_CERT" ]]; then
            echo "ERROR: EXTRA_CA_CERT のファイルを読めません: $EXTRA_CA_CERT" >&2
            return 1
        fi
        if ! grep -q 'BEGIN CERTIFICATE' "$EXTRA_CA_CERT"; then
            echo "ERROR: EXTRA_CA_CERT は PEM 形式の証明書（BEGIN CERTIFICATE）ではありません: $EXTRA_CA_CERT" >&2
            return 1
        fi
        if grep -q 'PRIVATE KEY' "$EXTRA_CA_CERT"; then
            echo "ERROR: EXTRA_CA_CERT に秘密鍵が含まれています。証明書だけのファイルを指定してください: $EXTRA_CA_CERT" >&2
            return 1
        fi
        export EXTRA_CA_CERT
        export PKR_VAR_extra_ca_cert="${PKR_VAR_extra_ca_cert:-$EXTRA_CA_CERT}"
    fi

    export PROJECT_NAME
    export PKR_VAR_image_name="${PKR_VAR_image_name:-${PROJECT_NAME}-base.qcow2}"
    export DIST_NAME="${DIST_NAME:-$PROJECT_NAME}"
    export BUILDER_IMAGE="${BUILDER_IMAGE:-${PROJECT_NAME}-builder:local}"
}

load_project_env
