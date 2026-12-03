# vm-image-template

Linux VM イメージ（Rocky Linux 8 + podman）を **Packer + QEMU/KVM** で自動ビルドし、VirtualBox 利用者向けの配布物（VDI + 管理スクリプトの zip）を作る雛形です。案件ごとにコピーして使います。

- 設計の考え方: [docs/PRINCIPLES.md](docs/PRINCIPLES.md)
- 設計書・手順書・文書の規約: [docs/README.md](docs/README.md)（用語は [CONTEXT.md](CONTEXT.md)）
- AI エージェント向けの作業手順: [AGENTS.md](AGENTS.md)

雛形のままでも、基盤部分（podman 入りの Rocky 8）だけの VM をビルドできます。初期パスワードだけは、環境変数で渡してください。

## 使い方

```bash
export PKR_VAR_login_password='...'   # 配布 VM の初期パスワード（build と dist で必要。ファイルには書かない）
./build.sh netcheck   # 必要な外部サイトへ到達できるか（失敗は原因を分類して表示）
./build.sh kvmcheck   # コンテナ内から KVM が使えるか
./build.sh validate   # packer validate
./build.sh build      # ビルド → output/*.qcow2
./build.sh dist       # 配布物 → dist/<名前>-virtualbox.zip
```

必要なもの: Docker、`/dev/kvm`（docker グループ + kvm 権限）。WSL2 で動作を想定しています。

雛形のまま `dist` を試すときは、`ALLOW_TEMPLATE_MARKERS=1 ./build.sh dist` とします（`dist-src/` の埋め忘れ確認と、初期パスワードの未設定を、警告だけにします）。

## 案件ごとの値（project.env）

案件ごとに変える値は、リポジトリ直下の `project.env` に集めています。`build.sh`、`.gitlab-ci.yml`、`make-dist.sh`、`net-check.sh` が、同じ方法で読み込みます。

| 書く場所 | 値 |
|---|---|
| `project.env` | 案件名（`PROJECT_NAME`）、配布 VM の資源（`DIST_VM_MEMORY_MB`、`DIST_VM_CPUS`）、既定値を変えたい Packer 変数（`PKR_VAR_名前=値`）、`PACKER_VERSION` |
| 環境変数・CI/CD 変数 | 初期パスワード（`PKR_VAR_login_password`）、プロキシ（`PROXY_URL`）、社内 CA の証明書（`EXTRA_CA_CERT`。SSL 検査のある環境だけ） |

- 環境変数が先に設定されていれば、`project.env` の値より優先されます（例: `PKR_VAR_cpus=8 ./build.sh build`）。
- 認証情報らしい名前（`PASSWORD`、`SECRET`、`TOKEN` など）を `project.env` に書くと、読み込み時に止まります。
- ログインユーザー（`PKR_VAR_login_user`。既定は `rocky`）は、ベースイメージの標準ユーザーに合わせます。`dist-src/vm.ps1` の `ssh` の接続表示（`ユーザー名@{0}`）と、`dist-src/README.txt` の「ユーザー:」にも同じ名前を書きます。食い違うと `make-dist.sh` が止まります。
- 案件名は `dist-src/vm.ps1` の `$VmName` と `packer/cloud-init/meta-data` にも、配布 VM の資源は `vm.ps1` と `dist-src/README.txt` にも書きます。ポートは `vm.ps1` の `$PortDefs` を正本にし、`README.txt` のポート表に同じ値を書きます。食い違うと `make-dist.sh` が止まります。`bash scripts/check-project.sh` で、単独でも確認できます。
- 初期パスワードは、`dist-src/README.txt` に目印 `@@LOGIN_PASSWORD@@` を書いておきます。`make-dist.sh` が、配布物を作るときに `PKR_VAR_login_password` の値へ置き換えます。イメージに焼き込んだ値と同じ値を渡してください（一致かどうかは確認できません）。

## 新しい案件での使い方

1. このリポジトリをコピーする。
2. `project.env` に、案件名と配布 VM の資源を書く。
3. 変更箇所を一覧する: `grep -rn "TEMPLATE:" --exclude-dir=.git --exclude='*.md' .`
4. 各箇所を埋めて、マーカーを消す。主な箇所は次のとおりです。
   - `dist-src/vm.ps1`: VM 名、配布 VM の資源（`project.env` と同じ値）、転送するポート（`$PortDefs`）
   - `packer/cloud-init/meta-data`: ホスト名（`project.env` の案件名と同じ値）
   - `dist-src/README.txt`: 利用者向けの説明（推奨スペックとポート表は、`vm.ps1` と同じ値）
   - `.gitlab-ci.yml`: Runner のタグ
5. `bash scripts/check-project.sh` で、上の値が食い違っていないか確認する。
6. `scripts/provision-app.sh` にアプリの導入を書き、`packer/rocky8.pkr.hcl` のアプリ用 provisioner を有効にする。
7. 下の「案件固有の判断」を書く。
8. `docs/` の `VMT-*` は雛形の仕様として、そのまま残す。案件で変えた点や固有部分は、案件の接頭辞の新しい文書に書く（接頭辞の決め方は [docs/README.md](docs/README.md) の命名の節）。

ビルド用 VM の資源、ベースイメージ、タイムゾーンなどの既定値を変えるときは、`packer/rocky8.pkr.hcl` を書き換えず、`project.env` の `PKR_VAR_*` で上書きします。

ベース OS を RHEL 系の別の版（Rocky 9、AlmaLinux など）に変えるときは、`project.env` の `PKR_VAR_base_image_url`、`PKR_VAR_base_image_checksum`、`PKR_VAR_login_user` の 3 つを変えます。`scripts/net-check.sh` の `CHECKS`（ミラーの確認先）も合わせてください。Rocky 9 と AlmaLinux での実ビルドは、未確認です。RHEL 系以外（Ubuntu など）は、対象外です。

## 構成

```
project.env                     案件ごとの値（案件名、配布 VM の資源、Packer 変数の上書き）
Dockerfile                      ローカル用ビルダー（中身は install-builder-deps.sh）
build.sh                        ローカルの入口（Docker 経由で packer / make-dist を実行）
.gitlab-ci.yml                  CI（net-check / kvm-check / build-image）
packer/rocky8.pkr.hcl           VM 定義
packer/cloud-init/              ビルド用 SSH 接続のための seed（user-data.tpl は login_user を埋め込む）
scripts/install-builder-deps.sh ビルダーへの導入（Dockerfile と CI で共通。Packer はチェックサム照合）
scripts/proxy-env.sh            プロキシを実行環境から拾う
scripts/project-env.sh          project.env を読み込む（build.sh・CI・make-dist.sh などが共通で使う）
scripts/check-project.sh        project.env と dist-src などの値の食い違いを確認する
scripts/net-check.sh            外部サイトへの到達性診断
scripts/hostdisk.sh             実ディスク残量の確認（WSL では C:）
scripts/provision-base.sh       基盤（podman、タイムゾーン、ロケール、ネットワーク）
scripts/provision-app.sh        アプリ（案件固有。既定は無効）
scripts/fetch-s3.sh             入力ファイルの取得（任意）
scripts/cleanup.sh              配布用の後始末
scripts/make-dist.sh            qcow2 → VDI → zip（Windows 向けの BOM・CRLF もここで付ける）
dist-src/                       配布物に入る管理スクリプトと説明
docs/                           設計書・手順書・テスト記録（規約は docs/README.md）
CONTEXT.md                      用語集
.github/                        文書の検証（GitHub Actions。GitLab では `.gitlab-ci.yml` の `docs-check`）
```

## プロキシ

プロキシの値はリポジトリに書きません。`scripts/proxy-env.sh` が実行環境の設定を拾います。

| 優先 | 取得元 |
|---|---|
| 1 | `PROXY_URL` / `NO_PROXY_LIST`（CI/CD 変数か手元の export。認証付きなら Masked にする） |
| 2 | `https_proxy` → `HTTPS_PROXY` → `http_proxy` → `HTTP_PROXY` |
| 3 | 無ければ直接接続 |

拾った値は、ビルダー（apt、curl、packer init、ベースイメージ取得）と、ビルド中の VM（dnf、podman pull）の両方に渡ります。

## 文字コードと改行

リポジトリ内のテキストはすべて UTF-8（BOM なし）・LF です（`.gitattributes` で固定）。配布物を作るときに、`make-dist.sh` が次のように変換します。

| ファイル | 配布物での形式 | 理由 |
|---|---|---|
| `*.ps1`, `*.txt` | UTF-8 BOM 付き・CRLF | Windows PowerShell 5.1 は BOM が無いと日本語を誤読する |
| `*.bat` | CRLF（BOM なし、ASCII のみ） | BOM を付けると cmd.exe が 1 行目を誤読する |

リポジトリの `dist-src/vm.ps1` を Windows で直接試すときは、PowerShell 7（`pwsh`）で実行してください。

## 注意点

- Packer の `shell` provisioner で `execute_command` を指定する場合、`{{ .Vars }}` を含めないと `environment_vars`（プロキシ設定など）が渡りません。
- Rocky 8 の cloud image は更新されません（2024-05 版が最新）。起動後に `dnf` でパッケージを更新します。
- プロキシが SSL 検査をしている環境では、社内 CA の証明書（PEM）のパスを、環境変数 `EXTRA_CA_CERT`（CI では File 型の CI/CD 変数）で渡します。ビルダーとビルド用 VM の信頼ストアに入り、配布 VM には残りません。証明書だけのファイルにしてください（秘密鍵が入っていると止まります）。実際の SSL 検査の環境での確認は、未実施です。

## 案件固有の判断

`docs/PRINCIPLES.md` の「ぶつかる所」で、雛形の既定と違う選択をしたら、ここに1行ずつ書きます。

- （例）完成品のイメージを配る ↔ 初回起動時に構築する: 初回起動時に構築する。DB の中身をイメージに含めないため。
