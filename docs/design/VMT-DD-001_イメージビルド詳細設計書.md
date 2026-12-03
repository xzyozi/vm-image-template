---
title: "イメージビルド詳細設計書"
document_type: "detailed_design"
document_number: "VMT-DD-001"
document_role: "normative"
ssot_scope: "module_behavior"
status: "draft"
version: "1.3"
created_at: "2026-12-02"
updated_at: "2026-12-03"
author: "プロジェクトチーム"
owner: "プロジェクトチーム"
purpose: "ビルドの入口、ビルダーの導入、実行環境の診断、Packer の VM 定義、プロビジョニング、配布用の後始末について、入力・処理順序・失敗時の振る舞いを定めるため"
related_documents:
  - "ドキュメントガバナンス（相対パス: ../README.md）"
  - "VMT-BD-001 基本設計書（相対パス: ./VMT-BD-001_基本設計書.md）"
  - "VMT-DD-002 配布物生成詳細設計書（相対パス: ./VMT-DD-002_配布物生成詳細設計書.md）"
  - "VMT-ENV-001 環境・開発基盤仕様書（相対パス: ../setup/VMT-ENV-001_環境・開発基盤仕様書.md）"
  - "VMT-TEST-001 雛形検証計画・結果報告書（相対パス: ../test/VMT-TEST-001_雛形検証計画・結果報告書.md）"
---

# 詳細設計書（機能・モジュール制御仕様）
**ビルドの入口から qcow2 の出力まで（C-001〜C-007）**

---

## 1. 概要とSSOT境界

### 1.1 モジュールの目的

開発者または CI が、同じスクリプト群で Rocky Linux 8（ベースイメージとログインユーザーを変えれば、RHEL 系の別の版）+ podman の qcow2 を作る。対象は [VMT-BD-001](./VMT-BD-001_基本設計書.md) の C-001〜C-007 で、ファイルは次のとおり。

- 入口: `build.sh`、`.gitlab-ci.yml`、`Dockerfile`
- 準備・診断: `scripts/install-builder-deps.sh`、`scripts/proxy-env.sh`、`scripts/project-env.sh`、`scripts/hostdisk.sh`、`scripts/net-check.sh`
- VM 定義: `packer/rocky8.pkr.hcl`、`packer/cloud-init/`
- ビルド用 VM 内: `scripts/provision-base.sh`、`scripts/provision-app.sh`、`scripts/cleanup.sh`
- 入力ファイルの取得（任意）: `scripts/fetch-s3.sh`

### 1.2 単一責任範囲 (SSOT) とデータ境界

- **本書の正本範囲**: `module_behavior`。上記ファイルの入力、処理順序、状態の判定、エラー時の振る舞いを定義する。
- **データ境界**: 本書の DTO は、環境変数・コマンド引数・Packer 変数として受け渡す値を指す。永続化するデータは無いため、データ構造仕様書は作らない。成果物の配置は 2.4 で定義する。
- **BDとの関係**: 構成要素の分担と境界は [VMT-BD-001](./VMT-BD-001_基本設計書.md) を正本とし、本書はそれを機能単位に具体化する。
- **他文書へ委譲する情報**: ツールの版と品質ゲートは [VMT-ENV-001](../setup/VMT-ENV-001_環境・開発基盤仕様書.md)、テストケースと結果は [VMT-TEST-001](../test/VMT-TEST-001_雛形検証計画・結果報告書.md) を正本とする。
- **外部公開契約**: 外部公開する機能は無い。
- **責務の対象外**: qcow2 から先の配布物の生成は [VMT-DD-002](./VMT-DD-002_配布物生成詳細設計書.md)、利用者 PC での VM 管理は [VMT-DD-003](./VMT-DD-003_VM管理スクリプト詳細設計書.md)。`provision-app.sh` の実装内容は案件ごとに決める。
- **矛盾時の扱い**: 本書とスクリプトの挙動が食い違ったら、意図した側を決めて両方を同じ変更で直す。

---

## 2. インターフェースと DTO (Data Transfer Object) 仕様

### 2.1 対象機能一覧

| 機能ID | 関数・機能名                       | 呼び出し元                          | 主な呼び出し先                                           | 同期 / 非同期 |  冪等性  | 外部副作用                                          | 公開範囲 |
| :----- | :--------------------------------- | :---------------------------------- | :------------------------------------------------------- | :-----------: | :------: | :-------------------------------------------------- | :------: |
| F-001  | `build.sh <サブコマンド>`          | 開発者                              | `docker build`、`docker run`、F-002〜F-005               |     同期      | 条件付き | `output/`・`dist/` の削除と再作成、`.cache/` の作成 |   内部   |
| F-002  | `install-builder-deps.sh`          | `Dockerfile`、CI の `.builder`      | apt、HashiCorp                                           |     同期      |   あり   | パッケージ導入、`/usr/local/bin/packer`             |   内部   |
| F-003  | `proxy-env.sh`（source）           | `build.sh`、CI、`net-check.sh`      | なし                                                     |     同期      |   あり   | 呼び出し元シェルの環境変数                          |   内部   |
| F-004  | `check_host_disk`（source）        | `build.sh`                          | `df`                                                     |     同期      |   あり   | なし                                                |   内部   |
| F-005  | `net-check.sh`                     | `build.sh netcheck`、CI `net-check` | `curl`                                                   |     同期      |   あり   | 外部サイトへの HTTP 要求                            |   内部   |
| F-006  | `packer build`（`rocky8.pkr.hcl`） | `build.sh build`、CI `build-image`  | QEMU、F-007〜F-009                                       |     同期      | 条件付き | `output/` の作成（`-force` で上書き）               |   内部   |
| F-007  | `provision-base.sh`                | F-006                               | `dnf`、`systemctl`、`timedatectl`、`localectl`、`podman` |     同期      |   あり   | ビルド用 VM の OS 設定                              |   内部   |
| F-008  | `provision-app.sh`                 | F-006（既定は無効）                 | `podman`                                                 |     同期      |   あり   | ビルド用 VM へのアプリ導入                          |   内部   |
| F-009  | `cleanup.sh`                       | F-006 の最後                        | `chpasswd`、`cloud-init`、`fstrim`                       |     同期      |   あり   | ビルド用 VM の痕跡削除とログイン設定                |   内部   |
| F-010  | `fetch-s3.sh`                      | 開発者（手動）                      | `aws s3 cp`、`aws s3 sync`                               |     同期      |   あり   | `files/` への書き込み（S3 は読み取りのみ）          |   内部   |
| F-011  | `project-env.sh`（source）         | `build.sh`、CI、`make-dist.sh`、`net-check.sh`、`check-project.sh` | なし | 同期 | あり | 呼び出し元シェルの環境変数 | 内部 |

F-001 の冪等性が条件付きなのは、`build` と `dist` が毎回 `output/`・`dist/` を作り直すためである。F-006 も `-force` で既存の出力を上書きする。

### 2.2 主要関数・機能の契約

#### 機能契約（機能ID: F-001）

- **機能概要**: ビルダーの Docker イメージを作り、サブコマンドに応じた処理をコンテナ内で実行する。

| サブコマンド    | 処理                                                                                   | 事前確認           |
| :-------------- | :------------------------------------------------------------------------------------- | :----------------- |
| `image`         | ビルダーイメージの作成だけ                                                             | なし               |
| `netcheck`      | F-005 を実行                                                                           | なし               |
| `kvmcheck`      | `/dev/kvm` を渡して `qemu-system-x86_64 -accel help` を実行                            | なし               |
| `validate`      | `packer init` と `packer validate`（出力先は `/tmp/validate-out`）                     | なし               |
| `build`（既定） | `output/` を削除して `packer init` と `packer build -force`。終了後に `output/` を表示 | 初期パスワードの確認、F-004（既定 10GB） |
| `dist`          | `make-dist.sh` を実行（[VMT-DD-002](./VMT-DD-002_配布物生成詳細設計書.md)）            | 初期パスワードの確認（`ALLOW_TEMPLATE_MARKERS=1` なら省略）、F-004（既定 6GB）  |

- **事前条件**: Docker が使える。`build` と `kvmcheck` では `/dev/kvm` にアクセスできる（`ACCELERATOR=tcg` なら `build` は不要）。
- **事後条件**: `build` は `output/<image_name>` と `output/manifest.json` を作る。コンテナ内で作ったファイル（`output/`、`.cache/`、`dist/`）の所有者を、ホストのユーザーに戻す。
- **タイムアウト / キャンセル**: 本体には無い。Packer の SSH 待ち（F-006）に従う。
- **ログ**: Packer の詳細ログは `PACKER_LOG=1` で出す。プロキシの値はコマンドラインに出さず、`docker run -e 変数名` で環境から引き継ぐ。
- **Packer 変数**: ホストにある `PKR_VAR_*` をすべて同じ方法（`-e 変数名`）でコンテナへ引き継ぐ。CI と同じく、export するだけで既定値を上書きできる。
- **案件の値**: 起動の最初に F-011 で `project.env` を読み込む。ビルダーのイメージ名（`BUILDER_IMAGE`）は案件名から決まる。`PROJECT_NAME`、`DIST_VM_MEMORY_MB`、`DIST_VM_CPUS` もコンテナへ引き継ぐ。`PACKER_VERSION` があれば、ビルダーを作るときの build-arg として渡す。
- **初期パスワード**: `build` と `dist` は、環境変数 `PKR_VAR_login_password` が未設定なら、`docker build` の前に止まる（`dist` は `ALLOW_TEMPLATE_MARKERS=1` のときだけ省略できる）。`validate` は値を使わないため、未設定なら仮の値で実行する。値は `-e 変数名` で渡し、コマンドラインに出さない。
- **社内 CA**: `EXTRA_CA_CERT`（ホスト側の証明書 PEM のパス）があれば、`docker build` の前に `.cache/extra-ca.crt` へ写す（Dockerfile が `/tmp/extra-ca.crt` に置き、F-002 が信頼ストアへ入れる）。実行時は、コンテナへ `-v ホスト側のパス:/run/extra-ca.crt:ro` で渡し、コンテナの中の `EXTRA_CA_CERT` と `PKR_VAR_extra_ca_cert` を `/run/extra-ca.crt` に差し替える。無いときは、前回の `.cache/extra-ca.crt` を消す。

#### 機能契約（機能ID: F-002）

- **機能概要**: Ubuntu / Debian 系のビルダーに `qemu-system-x86`、`qemu-utils`、`xorriso`、`zip`、`ca-certificates`、`curl`、`unzip`、`openssh-client` を導入し、社内 CA の証明書（環境変数 `EXTRA_CA_CERT` のパス、無ければ `/tmp/extra-ca.crt`）があれば、`ca-certificates` の導入の後、HashiCorp へ接続する前に、信頼ストアへ入れる。そのあと Packer を公式の `SHA256SUMS` と照合してから展開する。
- **事前条件**: root 権限。プロキシは呼び出し側で export 済み。
- **事後条件**: `packer version` が成功する。
- **失敗**: `set -eu` により、導入の失敗やチェックサムの不一致で非 0 終了する。

#### 機能契約（機能ID: F-003）

- **機能概要**: プロキシの値を次の優先順で1つ選び、変数をそろえて export する。
  1. `PROXY_URL`（明示指定）
  2. `https_proxy` → `HTTPS_PROXY` → `http_proxy` → `HTTP_PROXY`
  3. 無ければ空（直接接続）
- **事後条件**:
  - プロキシがあれば `http_proxy`、`https_proxy`、`HTTP_PROXY`、`HTTPS_PROXY` を同じ値にする（apt は小文字、一部のツールは大文字だけを見るため）。
  - `NO_PROXY_LIST` は `NO_PROXY_LIST` → `no_proxy` → `NO_PROXY` の順で選び、`localhost` と `127.0.0.1` を必ず含める。`no_proxy` と `NO_PROXY` も同じ値にする。
  - `PROXY_SOURCE` に採用した変数名（無ければ `(none)`）を入れる。
- **補助関数**: `mask_url` は URL の `user:pass@` を `***@` に置き換えて返す。表示には必ずこれを通す。

#### 機能契約（機能ID: F-004）

- **機能概要**: `check_host_disk <必要GB> [用途]` で実ディスクの空きを確認する。
- **判定先**: WSL（`/proc/version` に microsoft があり `/mnt/c` がある）では `/mnt/c` の空き。WSL の `df /` は vhdx の論理サイズで、実際に足りなくなるのは Windows の C: だからである。それ以外は作業ディレクトリの空き。
- **事後条件**: 空きが必要量以上なら 0 を返す。不足または取得失敗なら 1 を返す。`FORCE=1` のときは警告を出して 0 を返す。

#### 機能契約（機能ID: F-005）

- **機能概要**: 採用したプロキシ（伏せ字）と関連する環境変数の有無を表示し、`CHECKS` の各サイトへ `curl` で接続して結果を表にする。
- **判定**: `curl` が成功し、HTTP コードが `000` 以外なら到達できたとみなす（401 も到達できている）。失敗したら 4.1 の分類で原因を表示する。
- **事後条件**: 必須サイト（`CHECKS` の3列目が `1`）がすべて到達できれば 0、1つでも失敗すれば 1 で終わる。任意サイトの失敗は終了コードに影響しない。
- **タイムアウト**: 接続 8 秒、1 サイトあたり全体 20 秒。
- **ベースイメージの確認先**: `PKR_VAR_base_image_url`、無ければ `packer/rocky8.pkr.hcl` の `base_image_url` の既定値から、置き場所のディレクトリを求めて接続する。ファイル本体は取得しない。ベースイメージを差し替えても、確認先は自動で追従する。
- **案件での変更点**: `CHECKS`（`TEMPLATE:`）。ゲストの `dnf` のミラーやコンテナレジストリを変えたら合わせる。

#### 機能契約（機能ID: F-006）

- **機能概要**: Rocky 公式の GenericCloud qcow2 を `disk_image` 方式で起動し、cloud-init の NoCloud seed（ラベル `cidata`）で、ログインユーザー（`login_user`）の SSH 用のパスワードを入れ（`user-data` は `user-data.tpl` を `templatefile` で展開して作り、`meta-data` はそのまま置く）、プロビジョニングを順に実行する。最後に `manifest.json` を出す。
- **プロビジョニングの順序**:
  1. `cloud-init status --wait`（ユーザー作成と growpart の完了待ち。失敗しても続行）
  2. F-007
  3. F-008（既定はコメントアウト。入力ファイルがある場合は `files/` を VM の `/mnt/shared_files` に転送してから実行する。上限 2 時間）
  4. F-009
- **環境変数の受け渡し**: `shell` provisioner で `execute_command` を指定する場合は `{{ .Vars }}` を含める。含めないと `environment_vars` が渡らない（Packer の仕様）。スクリプトは `sudo -E bash -eu` で実行する。
- **事後条件**: `output/<image_name>`（qcow2、圧縮済み）と `output/manifest.json` がある。
- **タイムアウト**: SSH 待ちは `ssh_timeout`（既定 20 分。CI で tcg のときは 90 分）。

#### 機能契約（機能ID: F-007）

- **機能概要**: 次の3つを行い、最後に OS・podman・タイムゾーン・ロケール・自動起動・ネットワーク・ディスクの状態をログに出す。
  1. podman を導入し（導入済みなら飛ばす）、`podman-restart.service` を有効にする。`--restart always` のコンテナを VM の再起動時に起こすためである。
  2. タイムゾーンとロケールを設定する。ロケールが既に一致していれば飛ばす。
  3. コンテナネットワークを作る（既にあれば飛ばす）。
- **プロキシ**: `PROVISION_PROXY_URL` があれば環境変数に入れ、`/etc/dnf/dnf.conf` に `proxy=` を足す（`dnf` は環境変数のプロキシを見ないため）。この行は F-009 で消す。
- **再試行**: `dnf install podman` は 3 回まで、10 秒間隔。
- **社内 CA**: 環境変数 `EXTRA_CA_B64`（証明書 PEM を base64 の 1 行にした値。Packer 変数 `extra_ca_cert` のファイルから作る）があれば、最初に（`dnf` の前に）デコードして `/etc/pki/ca-trust/source/anchors/extra-ca.crt` に置き、`update-ca-trust extract` で信頼ストアへ入れる。PEM でなければ、置いたファイルを消して止まる。空なら何もしない。この証明書は F-009 が消す。

#### 機能契約（機能ID: F-008）

- **機能概要**: 案件のアプリを導入する。雛形では冒頭で非 0 終了する。実装しないまま有効にしたビルドを止めるためである。
- **書き方の約束**: 冪等にする。成否は結果の状態（応答する、スキーマがある など）で判定する。大きな入力ファイルは使い終わったら消す。ポートは `dist-src/vm.ps1` の `$PortDefs` の `GuestPort` と揃える。
- **案件で決めること**: ビルド中にコンテナを起動すると、DB やログがイメージに残る。完成品を配るか、初回起動を配布先で行うかを決め、`README.md` の「案件固有の判断」に記録する（[設計の考え方](../PRINCIPLES.md)「ぶつかる所」）。

#### 機能契約（機能ID: F-009）

- **機能概要**: 配布用にビルドの痕跡を消し、ログイン設定を入れる。

| 順   | 処理                                                                                                                | 理由                                                      |
| :--- | :------------------------------------------------------------------------------------------------------------------ | :-------------------------------------------------------- |
| 1    | `/etc/environment` のプロキシ行、`/etc/profile.d/proxy.sh`、`dnf.conf` の `proxy` 行、podman の drop-in を削除      | ビルド環境のプロキシを配布先へ持ち込まない                |
| 1b   | 社内 CA（`extra-ca.crt`）があれば削除し、`update-ca-trust extract` を実行する | 配布先の VM が、ビルドした側の CA を信頼しないようにする |
| 2    | シェル履歴、`dnf` のキャッシュ、ローテート済みログを削除し、`messages` と `secure` を空にし、journal を縮める       | 配布物を小さくし、ビルド時の記録を残さない                |
| 3    | `login_user`（`VM_LOGIN_USER`）のパスワードを `VM_LOGIN_PASSWORD` にし、`sshd_config.d/00-password-auth.conf` でパスワード認証を有効にする | VirtualBox では cloud-init で鍵やパスワードを注入できない |
| 4    | `authorized_keys` と SSH ホスト鍵を削除する                                                                         | 配布先の起動時にホスト鍵を作り直させる                    |
| 5    | cloud-init の状態を消し、`/etc/cloud/cloud-init.disabled` を作る                                                    | データソースの探索で起動が遅くなるのを防ぐ                |
| 6    | `/etc/machine-id` を空にする                                                                                        | 配布先の初回起動で作り直させる                            |
| 7    | `fstrim`。使えなければ空き領域をゼロで埋めて消す                                                                    | qcow2 の圧縮効率を上げる                                  |

- **事前条件**: `VM_LOGIN_USER` が英小文字・数字・`_`・`-` だけで（パスやコマンドに使うため）、そのユーザーがベースイメージにいる。`VM_LOGIN_PASSWORD` が空でない。どれかが満たされなければ、非 0 で終了する（ユーザーがいなければ、`login_user` をベースイメージの標準ユーザーに合わせるよう案内する）。
- **未確認事項**: Rocky 8 の `sshd_config` が `sshd_config.d/` を読み込むかは実機で確認していない（[VMT-TEST-001](../test/VMT-TEST-001_雛形検証計画・結果報告書.md) の TC-011）。

#### 機能契約（機能ID: F-010）

- **機能概要**: `FILES` の各ファイルを `aws s3 cp` で、`INCLUDE_PATTERNS` に合うファイルを `aws s3 sync` で `files/` に取得する。S3 へは書き込まない。
- **認証**: 実行環境に任せる。ローカルは `AWS_PROFILE`、CI は CI/CD 変数の `AWS_ACCESS_KEY_ID` と `AWS_SECRET_ACCESS_KEY`（Masked / Protected）。

#### 機能契約（機能ID: F-011）

- **機能概要**: 案件ごとの値（`project.env`）を読み込み、導出する値をそろえる。`build.sh`、CI の `.builder`、`make-dist.sh`、`net-check.sh`、`check-project.sh` が、同じ方法で使う（ローカルと CI で手順を分けないため）。
- **規則**:
  1. 環境変数が（空でなく）先に設定されていれば、`project.env` の値より優先する。CI/CD 変数や、`PKR_VAR_cpus=8 ./build.sh build` のような手元の指定で、上書きするため。
  2. `project.env` の値は export する。`PKR_VAR_*` は、そのまま Packer に届く。
  3. 案件名（`PROJECT_NAME`）から、次の既定値を導く。個別に指定されていればそちらを使う。`PKR_VAR_image_name` は `<案件名>-base.qcow2`、`DIST_NAME` は `<案件名>`、`BUILDER_IMAGE` は `<案件名>-builder:local`。
  4. ログインユーザー `PKR_VAR_login_user` は、無ければ `rocky` にする。英小文字・数字・`_`・`-` だけで、先頭は英小文字か `_` でなければならない（`cleanup.sh` でパスやコマンドに使うため）。
  5. 環境変数 `EXTRA_CA_CERT`（社内 CA の証明書 PEM のパス）があれば、読めること、`BEGIN CERTIFICATE` があること、`PRIVATE KEY` が無いことを確認し、Packer 変数 `extra_ca_cert`（`PKR_VAR_extra_ca_cert`）にも同じパスを渡す（`PKR_VAR_extra_ca_cert` が先に指定されていれば、それを使う）。
- **事前条件**: `project.env` がある（既定はリポジトリ直下。`PROJECT_ENV_FILE` で変えられる）。改行は LF。`PROJECT_NAME` があり、英小文字・数字・`.`・`_`・`-` だけで、先頭は英小文字か数字（Docker のイメージ名にも使うため）。
- **事後条件**: 上の変数が export されている。呼び出し元の `set -a` の状態は変えない。
- **失敗**: 次のとき、理由を標準エラーに出して 1 を返す（`set -e` の呼び出し元は、そこで止まる）。ファイルが無い、CRLF 改行、`PROJECT_NAME` が無い・不正、`login_user` が不正、`EXTRA_CA_CERT` が読めない・PEM でない・秘密鍵入り、認証情報らしい名前（`PASSWORD`、`PASSWD`、`SECRET`、`TOKEN`、`ACCESS_KEY`、`PRIVATE_KEY` を含む名前）が書かれている。

### 2.3 入力 DTO スキーマ・パラメータ仕様

#### 環境変数（F-001、F-003〜F-005、F-010、F-011）

| パラメータ名              | データ型 |    必須性    | 既定値                | 制約・用途                                                |
| :------------------------ | :------- | :----------: | :-------------------- | :-------------------------------------------------------- |
| `PROXY_URL`               | URL      |     任意     | 空                    | 明示するプロキシ。認証付きなら CI/CD 変数で Masked にする |
| `NO_PROXY_LIST`           | 文字列   |     任意     | `localhost,127.0.0.1` | カンマ区切りの除外先                                      |
| `http(s)_proxy` ほか      | URL      |     任意     | 空                    | `PROXY_URL` が無いときに拾う                              |
| `ACCELERATOR`             | 文字列   |     任意     | `kvm`                 | `kvm` または `tcg`                                        |
| `NEED_GB`                 | 整数     |     任意     | build 10 / dist 6     | F-004 の必要量                                            |
| `FORCE`                   | `0`/`1`  |     任意     | `0`                   | `1` で F-004 の不足を警告にする                           |
| `PACKER_LOG`              | `0`/`1`  |     任意     | `0`                   | Packer の詳細ログ                                         |
| `BUILDER_IMAGE`           | 文字列   |     任意     | `<案件名>-builder:local`    | ビルダーイメージ名。案件名から決まる（F-011）                         |
| `PACKER_VERSION`          | 版       |     任意     | スクリプトの既定値    | F-002 で導入する Packer の版                              |
| `PKR_VAR_login_password`  | 文字列   | `build`・`dist` で必須 | なし | 配布 VM の初期パスワード。ファイルには書かない。`validate` は、未設定なら仮の値で通す |
| `PROJECT_NAME`            | 文字列   | 必須（`project.env`） | なし | 案件名。英小文字・数字・`.`・`_`・`-` だけ（F-011） |
| `DIST_VM_MEMORY_MB` / `DIST_VM_CPUS` | 整数 | `dist` で必須（`project.env`） | なし | 配布 VM の資源。`check-project.sh` が `vm.ps1`・README.txt と突き合わせる |
| `PROJECT_ENV_FILE`        | パス     | 任意 | リポジトリ直下の `project.env` | 読み込むファイル（F-011） |
| `EXTRA_CA_CERT`           | パス     | 任意 | なし | 社内 CA の証明書（PEM）のパス。SSL 検査のある環境で、ビルダーとビルド用 VM に入れる。`project.env` には書かない（F-001、F-002、F-011） |
| `S3_BUCKET` / `S3_PREFIX` | 文字列   | F-010 で必須 | なし                  | 取得元                                                    |
| `AWS_REGION`              | 文字列   |     任意     | `ap-northeast-1`      | 取得元のリージョン                                        |
| `AWS_PROFILE`             | 文字列   |     任意     | 空                    | ローカルの認証プロファイル                                |

`DIST_NAME`、`SUMMARY_ONLY`、`ALLOW_TEMPLATE_MARKERS` は `build.sh` がコンテナへ引き継ぐだけで、意味は [VMT-DD-002](./VMT-DD-002_配布物生成詳細設計書.md) で定義する。

#### Packer 変数（F-006。環境変数 `PKR_VAR_<名前>` でも渡せる）

| パラメータ名          | データ型 | 既定値                                | 制約・用途                                                           |
| :-------------------- | :------- | :------------------------------------ | :------------------------------------------------------------------- |
| `base_image_url`      | URL      | Rocky 8.10 GenericCloud（2024-05-28） | 変えるときはチェックサムも変える。案件では `project.env` の `PKR_VAR_base_image_url` で上書きする |
| `base_image_checksum` | 文字列   | `sha256:` で始まる値                  | ベースイメージの照合                                                 |
| `cpus` / `memory`     | 整数     | 4 / 4096 | ビルド用 VM の資源（`memory` は MB）。案件では `project.env` の `PKR_VAR_cpus` などで上書きする |
| `disk_size`           | 文字列   | `60G`                                 | 仮想ディスクの論理サイズ。qcow2 の実ファイルは使用量分だけ           |
| `accelerator`         | 文字列   | `kvm`                                 | `kvm` または `tcg`                                                   |
| `ssh_timeout`         | 期間     | `20m`                                 | tcg では長くする                                                     |
| `proxy_url`           | URL      | 空                                    | sensitive。F-007 へ渡す                                              |
| `no_proxy`            | 文字列   | `localhost,127.0.0.1`                 | F-007 へ渡す                                                         |
| `timezone`            | 文字列   | `Asia/Tokyo` | F-007 へ `TIMEZONE` として渡す。案件では `project.env` の `PKR_VAR_timezone` で上書きする |
| `locale`              | 文字列   | `ja_JP.UTF-8` | F-007 へ `LOCALE` として渡す。案件では `project.env` の `PKR_VAR_locale` で上書きする |
| `network_name`        | 文字列   | `app_net` | F-007 と F-008 へ `NETWORK_NAME` として渡す。案件では `project.env` の `PKR_VAR_network_name` で上書きする |
| `login_password`      | 文字列   | なし（必須） | sensitive。既定値を置かない。環境変数 `PKR_VAR_login_password` で渡し、F-009 へ `VM_LOGIN_PASSWORD` として渡す。未設定のビルドは Packer が止まる |
| `login_user`          | 文字列   | `rocky` | ベースイメージの標準ユーザー。cloud-init の `user-data`、ビルド中の SSH 接続、F-009 へ `VM_LOGIN_USER` として渡す。案件では `project.env` の `PKR_VAR_login_user` で上書きする |
| `extra_ca_cert`       | パス     | 空 | 社内 CA の証明書（PEM）のパス。空なら何もしない。あれば `base64encode(file(...))` で 1 行にして、F-007 へ `EXTRA_CA_B64` として渡す（F-001 が、コンテナ内のパスを入れる） |
| `output_directory`    | パス     | `output`                              | 出力先                                                               |
| `image_name`          | 文字列   | `app-vm-base.qcow2` | 出力ファイル名。`build.sh` と CI は、案件名から `<案件名>-base.qcow2` を渡す（F-011）。この既定値は、それを使わずに packer を直接実行したときだけ使われる |

#### ビルド用 VM 内の環境変数（F-007〜F-009）

| パラメータ名          | 対象         | 既定値                | 用途                                 |
| :-------------------- | :----------- | :-------------------- | :----------------------------------- |
| `PROVISION_PROXY_URL` | F-007、F-008 | 空                    | VM 内の `dnf` と `podman` のプロキシ |
| `PROVISION_NO_PROXY`  | F-007、F-008 | `localhost,127.0.0.1` | 除外先                               |
| `TIMEZONE`            | F-007        | `Asia/Tokyo`          | Packer 変数 `timezone` から渡す      |
| `LOCALE`              | F-007        | `ja_JP.UTF-8`         | Packer 変数 `locale` から渡す        |
| `NETWORK_NAME`        | F-007、F-008 | `app_net`             | Packer 変数 `network_name` から渡す  |
| `VM_LOGIN_PASSWORD`   | F-009        | なし（必須）          | `login_password` から渡す            |
| `VM_LOGIN_USER`       | F-009        | なし（必須）          | Packer 変数 `login_user` から渡す     |
| `EXTRA_CA_B64`        | F-007        | 空                    | 社内 CA の証明書 PEM を base64 の 1 行にした値（Packer 変数 `extra_ca_cert` から渡す） |

### 2.4 出力 DTO スキーマ・戻り値仕様

| 出力                              | 作る機能  | 内容                                           | Git 管理 |
| :-------------------------------- | :-------- | :--------------------------------------------- | :------: |
| `output/<image_name>`             | F-006     | 圧縮済み qcow2                                 |  管理外  |
| `output/manifest.json`            | F-006     | Packer のビルド記録（パスは除く）              |  管理外  |
| `.cache/packer`、`.cache/plugins` | F-001、CI | ベースイメージと Packer プラグインのキャッシュ |  管理外  |
| `files/`                          | F-010     | アプリフェーズの入力ファイル                   |  管理外  |

- **終了コード**: すべて 0 が成功、非 0 が失敗。F-005 だけは「必須サイトに到達できない」を 1 で返す。
- **再試行可否**: いずれも再実行できる。F-001 の `build` は `output/` を消して作り直す。

---

## 3. 処理フロー・シーケンス・状態遷移ロジック (Mermaid 図)

### 3.1 処理フロー・シーケンス / 状態遷移図

- **図の正本**: シーケンス図。判定条件は 3.2 の表を正本とする。
- **対象機能ID**: F-001、F-004、F-006〜F-009

```mermaid
sequenceDiagram
    autonumber
    participant Dev as 開発者
    participant Build as build.sh
    participant Docker as ビルダーコンテナ
    participant Packer as packer build
    participant VM as ビルド用 VM

    Dev->>Build: ./build.sh build
    Build->>Build: hostdisk.sh と proxy-env.sh を読み込む
    Build->>Docker: docker build（install-builder-deps.sh）
    Build->>Build: check_host_disk（不足なら終了）
    Build->>Build: output/ を削除
    Build->>Docker: docker run（--device /dev/kvm）
    Docker->>Packer: packer init と packer build -force
    Packer->>VM: ベース qcow2 と cidata seed で起動
    Packer->>VM: SSH 接続（login_user / ビルド用パスワード）
    Packer->>VM: cloud-init の完了待ち
    Packer->>VM: provision-base.sh
    opt アプリフェーズを有効にした場合
        Packer->>VM: files/ を /mnt/shared_files へ転送
        Packer->>VM: provision-app.sh
    end
    Packer->>VM: cleanup.sh
    Packer->>VM: shutdown
    Packer-->>Docker: output/*.qcow2 と manifest.json
    Docker->>Docker: 所有者をホストのユーザーに戻す
    Docker-->>Build: 終了コード
    Build-->>Dev: output/ の一覧
```

CI の `build-image` は、ビルダーコンテナを使わずにジョブコンテナへ F-002 で導入し、同じ `packer build` と `make-dist.sh` を続けて実行する。`/dev/kvm` が使えなければ tcg に切り替え、SSH 待ちを 90 分にする。

### 3.2 状態遷移およびルーティングルール

- **初期状態**: `build.sh` の起動。
- **終端状態**: 成功（qcow2 がある）または失敗（非 0 終了）。
- **未定義イベントの扱い**: 未知のサブコマンドは使い方を表示して 1 で終わる。

| 現在の状態           | 結果                          | 次の状態             | 判定条件                         | 副作用・ログ                      |
| :------------------- | :---------------------------- | :------------------- | :------------------------------- | :-------------------------------- |
| ディスク確認         | 空きが必要量以上              | ビルダー実行         | `check_host_disk` が 0           | `[disk]` 行に必要量と空きを出す   |
| ディスク確認         | 不足または取得失敗            | 失敗                 | 1 が返り、`FORCE=1` ではない     | 不足量を表示                      |
| アクセラレーター選択 | `/dev/kvm` に書き込める（CI） | KVM でビルド         | `-c /dev/kvm` かつ `-w /dev/kvm` | `accelerator=kvm ssh_timeout=20m` |
| アクセラレーター選択 | 使えない（CI）                | tcg でビルド         | 上記以外                         | 警告を出し、`ssh_timeout=90m`     |
| SSH 待ち             | 接続できた                    | プロビジョニング     | `ssh_timeout` 以内               | なし                              |
| SSH 待ち             | 時間切れ                      | 失敗                 | `ssh_timeout` を超えた           | Packer のエラー                   |
| 各プロビジョニング   | 0 で終了                      | 次のプロビジョニング | `bash -eu` の終了コード          | 各スクリプトのログ                |
| 各プロビジョニング   | 非 0 で終了                   | 失敗                 | 同上                             | Packer がビルド用 VM を破棄する   |

---

## 4. エラー処理・失敗契約

### 4.1 エラー分類と対処方針

| エラー                      | 検出箇所 | 判定基準                           |  再試行   | 利用者・運用者対応                                       | データ保持               |
| :-------------------------- | :------- | :--------------------------------- | :-------: | :------------------------------------------------------- | :----------------------- |
| ディスク不足                | F-004    | 空き < 必要量、または `df` の失敗  |   手動    | 容量を空けるか、空きのある環境で実行する                 | 変更なし                 |
| プロキシ名を解決できない    | F-005    | `curl` exit 5                      |   手動    | プロキシのホスト名を確認する                             | 変更なし                 |
| DNS 解決失敗                | F-005    | `curl` exit 6                      |   手動    | プロキシが必要か確認する                                 | 変更なし                 |
| 接続できない・タイムアウト  | F-005    | `curl` exit 7、28                  |   手動    | FW の許可、または `PROXY_URL` を設定する                 | 変更なし                 |
| TLS 証明書エラー            | F-005    | `curl` exit 35、51、58、60、77、83 |   手動    | SSL 検査の有無を確認する。社内 CA の証明書（PEM）を、環境変数 `EXTRA_CA_CERT` で渡す | 変更なし                 |
| 接続が切断された            | F-005    | `curl` exit 56                     |   手動    | プロキシが拒否していないか確認する                       | 変更なし                 |
| Packer のチェックサム不一致 | F-002    | `sha256sum -c` の失敗              |   手動    | `PACKER_VERSION` と取得元を確認する                      | 導入しない               |
| ベースイメージの不一致      | F-006    | `iso_checksum` の照合失敗          |   手動    | URL とチェックサムを両方確認する                         | 出力なし                 |
| SSH 待ちの時間切れ          | F-006    | `ssh_timeout` 超過                 |   手動    | KVM の有無を確認する。tcg なら `ssh_timeout` を延ばす    | 出力なし                 |
| `dnf install podman` の失敗 | F-007    | 3 回失敗                           | 自動 3 回 | VM 内のプロキシとミラーへの到達性を確認する              | 出力なし                 |
| アプリフェーズが未実装      | F-008    | 雛形の冒頭で `exit 1`              |   なし    | `provision-app.sh` を実装してからマーカーの2行を消す     | 出力なし                 |
| 初期パスワード未設定        | F-009    | `VM_LOGIN_PASSWORD` が空           |   なし    | Packer 変数 `login_password` を設定する                  | 出力なし                 |
| 初期パスワードが渡されていない | F-001 | `build`・`dist` で `PKR_VAR_login_password` が空 | なし | 環境変数（CI では CI/CD 変数）で渡す。ファイルには書かない | 何も作らない |
| 案件設定の不備 | F-011 | `project.env` が無い、CRLF 改行、`PROJECT_NAME` が無い・不正、認証情報らしい名前がある | なし | 表示された理由に従って `project.env` を直す | 何も作らない |
| ログインユーザーが不正・存在しない | F-011、F-009 | `login_user` が形式に合わない、またはベースイメージにそのユーザーがいない | なし | `PKR_VAR_login_user` を、ベースイメージの標準ユーザーに合わせる | 何も作らない / 出力なし |
| 社内 CA の証明書が不正 | F-011、F-007 | `EXTRA_CA_CERT` が読めない・PEM でない・秘密鍵入り。VM 内で base64 を戻した結果が PEM でない | なし | 証明書だけの PEM ファイルを指定する | 何も作らない / 出力なし |
| S3 の取得失敗               | F-010    | `aws` の非 0 終了                  |   手動    | 認証（`AWS_PROFILE` または CI/CD 変数）とパスを確認する  | 取得済みのファイルは残る |

---

## 5. 機能テスト要件

### 5.1 機能テスト要件一覧

| 要件ID | 対象機能ID   | 保証すべき振る舞い・条件                                                        | 検証観点     | 対応テストケース |
| :----- | :----------- | :------------------------------------------------------------------------------ | :----------- | :--------------- |
| TR-001 | 全体         | シェルスクリプトに構文エラーが無い                                              | 静的         | TC-001           |
| TR-002 | F-005        | 必須サイトにすべて到達できれば 0、1つでも失敗すれば原因を表示して 1 で終わる    | 正常 / 異常  | TC-004           |
| TR-003 | F-001        | `kvmcheck` でコンテナ内から KVM が使える                                        | 正常         | TC-005           |
| TR-004 | F-006        | `validate` が成功する                                                           | 正常         | TC-006           |
| TR-005 | F-006〜F-009 | KVM ありの `build` で qcow2 と `manifest.json` ができ、基盤フェーズの結果が出る | 正常         | TC-007           |
| TR-006 | F-004        | 空きが不足すると `build` を始める前に止まる                                     | 異常         | TC-008           |
| TR-007 | F-008        | 未実装のまま有効にしたビルドは失敗する                                          | 異常         | TC-009           |
| TR-008 | F-003        | ログとコマンドラインに、プロキシの認証情報が出ない                              | セキュリティ | TC-010           |
| TR-009 | F-009        | 配布 VM にパスワードで SSH ログインできる                                       | 正常         | TC-011           |
| TR-010 | F-011 | `project.env` の値が export され、環境変数が優先され、案件名から既定値が導かれる。不正な `project.env`（案件名なし・大文字・CRLF・認証情報らしい名前）では止まる | 正常 / 異常 | TC-021 |
| TR-011 | F-001 | ホストの `PKR_VAR_*` と案件の値（`PROJECT_NAME` など）が、コンテナへ引き継がれる（値はコマンドラインに出ない）。`PACKER_VERSION` は build-arg で渡る | 正常 | TC-022 |
| TR-012 | F-001 | `build`・`dist` は、`PKR_VAR_login_password` が未設定なら、`docker` を呼ぶ前に止まる。`validate` は仮の値で通る | 異常 / 正常 | TC-026 |
| TR-013 | F-011、F-009 | `login_user` の既定は `rocky`。環境変数と `project.env` で変えられる。不正な名前（大文字、パスを含む、記号）は止まる。F-009 は、いないユーザーなら止まり、いれば、そのユーザーにパスワードを設定する | 正常 / 異常 | TC-030 |
| TR-014 | F-011、F-001 | `EXTRA_CA_CERT` は、読めない・PEM でない・秘密鍵入りなら止まる。正しければ Packer 変数に渡り、`build.sh` がコンテナへ読み取り専用で渡す（コンテナ内のパスに差し替える）。無いときは前回の証明書が残らない | 正常 / 異常 | TC-032 |
| TR-015 | F-002、F-007、F-009 | 社内 CA は、ビルダーでは HashiCorp への接続の前に、ビルド用 VM では `dnf` の前に入り、配布前に消える。PEM でなければ止まる | 正常 / 異常 | TC-033 |
| TR-016 | F-006 | `packer validate` と `build` が、`user-data` の `templatefile`（`cd_content`）と `extra_ca_cert` の `locals` で通る。SSL 検査のある環境でビルドが通る | 正常 | TC-034、TC-035 |

### 5.2 適用する品質ゲート

- **品質ゲートの正本**: [VMT-ENV-001](../setup/VMT-ENV-001_環境・開発基盤仕様書.md) の 4.4
- **適用するゲートID**: QG-001、QG-005

---

## 6. 作成完了チェック

- [x] `document_role`、`ssot_scope`、`status`、`owner`をFrontmatterへ設定した。
- [x] 対象機能一覧のIDと、契約・DTO・状態遷移・機能テスト要件のIDが対応している。
- [x] 呼び出し元・呼び出し先、同期方式、冪等性、外部副作用、公開範囲を記入した。
- [x] 外部公開する機能は、IF/API仕様書を参照するか、機能契約に互換性・認証方針を記入した（該当なし）。
- [x] 事前条件、事後条件、タイムアウト、キャンセル、ログ・相関IDを記入した。
- [x] 入力・出力DTOの必須性、NULL可否、制約、異常時形式を記入した。
- [x] 初期状態、終端状態、未定義イベント、状態不変条件を記入した。
- [x] エラーコード/例外型、再試行安全条件、利用者・運用者対応、データ保持契約を記入した。
- [x] 機能テスト要件ごとに検証観点と、テスト計画・結果報告書の対応ケースIDを記入した。
- [x] 品質ゲートは環境・開発基盤仕様書のゲートIDを参照し、実行コマンド・合格基準・テストケースを本書へ再掲していない。
- [x] Mermaidのサンプル状態名・エラー名・閾値および未置換の `[ ... ]` が残っていない。

---

## 7. 改訂履歴 (Change Log)

| 版数    | 改訂日     | 変更者             | 変更内容・変更理由 (Why)                         |
| :------ | :--------- | :----------------- | :----------------------------------------------- |
| Rev.1.0 | 2026-12-02 | プロジェクトチーム | 新規作成（初版制定）。実装から振る舞いを起こした |
| Rev.1.1 | 2026-12-03 | プロジェクトチーム | Packer 変数の引き継ぎ（#4）、VM 内の設定値の受け渡し（#5）、ベースイメージの確認先の追従（#7）を反映 |
| Rev.1.2 | 2026-12-03 | プロジェクトチーム | `project.env` の読み込み（F-011）、`build.sh` の初期パスワード確認、`login_password` の既定値の廃止を反映（#3） |
| Rev.1.3 | 2026-12-03 | プロジェクトチーム | `login_user`（F-006、F-009、F-011）と、社内 CA（F-001、F-002、F-007、F-009、F-011）を反映（#8、#10） |
