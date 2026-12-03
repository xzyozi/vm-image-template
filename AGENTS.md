# AGENTS.md

このリポジトリは、Linux VM イメージを Packer + QEMU/KVM でビルドし、VirtualBox 利用者向けの配布物（VDI + 管理スクリプト）を作る雛形です。案件ごとにコピーして使います。設計の考え方は `docs/PRINCIPLES.md` を正本とします。

## 守ること

1. 環境に依存する値（プロキシ、社内ホスト名、認証情報、バケット名）をファイルに書かない。環境変数か CI/CD 変数から受け取る。配布 VM の初期パスワードは `PKR_VAR_login_password` で渡し、`project.env` にも書かない。
2. ローカルと CI で手順を分けない。ビルダーへの導入は `scripts/install-builder-deps.sh` だけで管理する。手順を足すときは、`build.sh` と `.gitlab-ci.yml` が同じスクリプトを呼ぶ形にする。
3. プロビジョニングは冪等にする。作る前に「既にあるか」を確認する。
4. 失敗は早く、原因が分かる文言で出す。成否は終了コードだけでなく、結果の状態で判定する。
5. リポジトリ内のテキストは UTF-8（BOM なし）・LF。Windows 向けの BOM と CRLF は `make-dist.sh` が付ける。`dist-src/*.bat` には日本語を書かない。
6. 汎用部分は案件の都合で書き換えない。案件固有の処理は固有ファイルに書く。汎用部分の不具合を直したら、雛形リポジトリにも反映するようユーザーに伝える。

| 区分 | ファイル |
|---|---|
| 汎用 | `build.sh`, `Dockerfile`, `scripts/` の proxy-env / project-env / check-project / hostdisk / install-builder-deps / make-dist / cleanup / provision-base |
| 固有 | `project.env`, `scripts/provision-app.sh`, `scripts/fetch-s3.sh`, `dist-src/README.txt` |
| 汎用だが一部固有 | `packer/rocky8.pkr.hcl`, `packer/cloud-init/meta-data`, `dist-src/vm.ps1`, `scripts/net-check.sh`, `.gitlab-ci.yml`（`TEMPLATE:` の箇所だけ） |

## 新しい案件を立ち上げる手順

1. `grep -rn "TEMPLATE:" --exclude-dir=.git --exclude='*.md' .` で変更箇所を一覧する。
2. ユーザーに確認する: 案件名、VM の資源、転送するポート、導入するアプリと入力ファイルの取得元、配布先の利用者（LAN 公開の有無）、初期パスワードの渡し方（CI/CD 変数か手元の export）。
3. まず `project.env` に案件名と配布 VM の資源を書く。次に、各 `TEMPLATE:` 箇所を埋め、決めた箇所のマーカーを消す。ビルド用 VM の資源やベースイメージなどの既定値を変えるときは、`packer/rocky8.pkr.hcl` を書き換えず、`project.env` の `PKR_VAR_*` で上書きする（ベース OS を変えるなら、URL・チェックサム・`PKR_VAR_login_user` の 3 つ）。SSL 検査のある環境では、社内 CA の証明書（PEM）のパスを `EXTRA_CA_CERT` で渡す。
4. `bash scripts/check-project.sh` で、`project.env` と `vm.ps1`・`README.txt`・`meta-data` の値が一致しているか確認する。
5. `provision-app.sh` を実装し、`packer/rocky8.pkr.hcl` のアプリ用 provisioner のコメントを外す。
6. `docs/PRINCIPLES.md` の「ぶつかる所」で選んだ方針を、`README.md` の「案件固有の判断」に1行ずつ記録する。
7. `docs/` の `VMT-*` は雛形の仕様として、そのまま残す。案件で変えた点や固有部分は、案件の接頭辞（`PROJECT_PREFIX`）の新しい文書に書き、`docs/README.md` の接頭辞の節に、案件の接頭辞を 1 行足す。
8. 下の検証を行う。

## 検証

- 構文: `bash -n build.sh scripts/*.sh`、`dist-src/vm.ps1` は PowerShell のパーサーで解析する。
- 文書: `python .github/scripts/validate_docs.py docs README.md`（GitLab CI の `docs-check` も同じ）。挙動を変えたら、`docs/design/` の該当する設計書も同じ変更で更新する。
- 案件設定: `bash scripts/check-project.sh`（`project.env` と `vm.ps1`・`README.txt`・`meta-data` の値の一致。雛形のままなら `ALLOW_TEMPLATE_MARKERS=1`）。
- 実ビルド（WSL2 + KVM が必要）: `PKR_VAR_login_password` を設定してから、`./build.sh netcheck` → `./build.sh build` → `./build.sh dist`。
- 配布物: VirtualBox の PC で install → SSH ログイン → stop → start → remove（N で中止して VM が動いたままか）を確認する。
- `dist-src/` に `TEMPLATE:` が残っていると `make-dist.sh` は止まる。雛形自体の動作確認だけなら `ALLOW_TEMPLATE_MARKERS=1` を付ける。

実ビルドと配布物の確認はユーザーの環境でしかできない。実行していない検証は、実行していないと報告する。
