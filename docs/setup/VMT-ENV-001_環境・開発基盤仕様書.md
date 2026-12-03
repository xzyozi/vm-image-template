---
title: "環境・開発基盤仕様書"
document_type: "environment_specification"
document_number: "VMT-ENV-001"
document_role: "normative"
ssot_scope: "environment"
status: "draft"
version: "1.4"
created_at: "2026-12-02"
updated_at: "2026-12-03"
author: "プロジェクトチーム"
owner: "プロジェクトチーム"
purpose: "VM イメージのビルド環境、CI、配布先の環境について、変えられない条件・ツールの版・秘密情報の扱い・品質ゲートを定めるため"
related_documents:
  - "ドキュメントガバナンス（相対パス: ../README.md）"
  - "VMT-BD-001 基本設計書（相対パス: ../design/VMT-BD-001_基本設計書.md）"
  - "VMT-OP-001 イメージビルド・配布物作成手順書（相対パス: ../how-to/VMT-OP-001_イメージビルド・配布物作成手順書.md）"
  - "ドキュメント検証スクリプト運用（相対パス: ./doc_validation.md）"
  - "Mermaid CI 検証運用（相対パス: ./mermaid_ci_validation.md）"
---

# 環境・開発基盤仕様書
**ビルダー（WSL2 + Docker / GitLab Runner）と配布先（Windows + VirtualBox）**

---

## 1. 目的・対象範囲

- **目的**: ローカルと CI で同じビルダーを使い、同じ入力から同じ VM イメージを作れるようにする。
- **対象環境**: 開発者のローカル（WSL2）、GitLab CI、利用者の PC。
- **対象範囲**: ビルダーの OS とツール、Packer とプラグイン、ベースイメージ、CI のジョブ、プロキシと秘密情報、配布先の要件、品質ゲート。
- **対象外**: 案件のアプリの実行環境（`provision-app.sh` の中身）、配布物の保管先。

## 2. ハード要件・制約

- **必須プラットフォーム・ハードウェア**:
  - ビルド: x86_64。QEMU で KVM を使うため、`/dev/kvm` にアクセスできること（ローカルは docker グループと kvm 権限、CI は Runner の `config.toml` で `devices = ["/dev/kvm"]`）。KVM が無い場合の tcg は、ビルドに数時間かかる。
  - ビルド用 VM の既定の資源: CPU 4、メモリ 4096MB、仮想ディスク 60G。
  - 利用者 PC: Windows、VirtualBox 7.x。配布 VM の既定はメモリ 4096MB、CPU 2。
- **互換性・契約・規制**:
  - Rocky Linux 8 の cloud image は 2024-05 版（8.10）が最新で、これ以降は更新されない。
  - ベース OS は、RHEL 系の別の版（Rocky 9、AlmaLinux など）に変えられる。変えるのは `PKR_VAR_base_image_url`・`PKR_VAR_base_image_checksum`・`PKR_VAR_login_user` の 3 つ（`net-check.sh` の `CHECKS` のミラーも合わせる）。Rocky 9 と AlmaLinux での実ビルドは未確認。RHEL 系以外（Ubuntu など）は対象外。Rocky 8 のセキュリティ更新は 2029 年 5 月までなので、それまでに移行できる。
  - VirtualBox には cloud-init のデータソースが無い。配布 VM のログイン情報はイメージに焼き込む。
  - 配布物のスクリプトは Windows PowerShell 5.1 と cmd.exe で動く必要がある（文字コードの規則は [VMT-DD-002](../design/VMT-DD-002_配布物生成詳細設計書.md)）。
- **ネットワーク・アクセス制約**: ビルドには次の外部サイトへの接続が必要。プロキシが必要な環境では実行環境の変数で渡す。

| サイト                          | 用途                                       | 必須 |
| :------------------------------ | :----------------------------------------- | :--: |
| Ubuntu apt                      | ビルダーへの QEMU などの導入               | 必須 |
| releases.hashicorp.com          | Packer 本体                                | 必須 |
| github.com、api.github.com      | `packer init`（qemu プラグイン）           | 必須 |
| dl.rockylinux.org               | ベース qcow2                               | 必須 |
| mirrors.rockylinux.org          | ビルド用 VM 内の `dnf`                     | 必須 |
| Docker Hub（registry・auth・CDN）| コンテナイメージの取得                    | 任意 |

  正本は `scripts/net-check.sh` の `CHECKS`。プロキシが SSL 検査をしている環境では、社内 CA の証明書（PEM）を環境変数 `EXTRA_CA_CERT` で渡す（4.5）。ビルダーとビルド用 VM に入り、配布 VM には残らない。

- **その他の制約**:
  - ディスクの空き: `build` に 10GB、`dist` に 6GB（基盤のみの目安）。WSL では Windows の C: の空きで判断する。
  - 利用者 PC の導入時のピーク容量は、`make-dist.sh` が出す目安（zip + VDI × 2）を `dist-src/README.txt` に書く。
  - CI の `build-image` のタイムアウトは 5 時間。
- **対応しない環境**（必要な案件が出たときに、実際の要件に合わせて汎用部分を直す）:
  - x86_64 以外のビルダー。Packer を `linux_amd64` で取得し（`install-builder-deps.sh`）、QEMU は `qemu-system-x86` を使う。ARM のビルダーでは動かない。
  - podman を使わない案件。基盤フェーズ（`provision-base.sh`）は、podman を導入し、`podman-restart.service` を有効にし、コンテナネットワークを作る。

## 3. 環境概要

| 環境         | 用途                                 | プラットフォーム / 実行方式                                        | 所有者             | 更新・廃止方針                                   |
| :----------- | :----------------------------------- | :----------------------------------------------------------------- | :----------------- | :----------------------------------------------- |
| ローカル     | 開発者のビルドと検証                 | WSL2 上の Docker。ビルダーは `Dockerfile` から作るコンテナ        | 開発者             | `install-builder-deps.sh` の変更で更新           |
| GitLab CI    | ビルドと配布物の作成                 | GitLab Runner（Docker executor）の `ubuntu:24.04` ジョブコンテナ   | 案件のチーム       | 同上。Runner のタグは `.gitlab-ci.yml`（`TEMPLATE:`） |
| GitHub Actions | 文書の検証（雛形を GitHub に置いた場合） | `ubuntu-latest`                                                | プロジェクトチーム | `.github/workflows/` の変更で更新                 |
| 利用者の PC  | 配布 VM の実行                       | Windows + VirtualBox 7.x                                           | 利用者             | 配布物を作り直して配る                           |

## 4. 適用する環境要素

### 4.1 言語・ランタイム・実行基盤

| 対象                 | 版・形式                                  | 固定方法・正本                                                  |
| :------------------- | :---------------------------------------- | :-------------------------------------------------------------- |
| ビルダーの OS        | Ubuntu 24.04                              | `Dockerfile` の `FROM`、`.gitlab-ci.yml` の `image`            |
| シェル               | bash                                      | 各スクリプトの shebang                                          |
| ゲスト OS            | Rocky Linux 8.10 GenericCloud（2024-05-28）。別の版は URL・チェックサム・ログインユーザーで変える | `packer/rocky8.pkr.hcl` の `base_image_url`・`base_image_checksum`・`login_user`（案件では `project.env`） |
| コンテナ実行環境     | podman（ゲスト OS の `dnf` で導入）       | 版は固定しない。基盤フェーズのログに出す                        |
| 配布先のスクリプト   | Windows PowerShell 5.1 以降、cmd.exe      | `dist-src/`                                                    |
| 文書の検証           | Python 3.9 以降（標準ライブラリのみ）     | `.github/scripts/validate_docs.py`。CI では 3.12               |

### 4.2 ツールチェーン・依存関係

| ツール            | 版                     | 固定方法・正本                                                     |
| :---------------- | :--------------------- | :----------------------------------------------------------------- |
| Packer            | 1.16.2                 | `install-builder-deps.sh` の `PACKER_VERSION`。公式の `SHA256SUMS` で照合 |
| Packer qemu プラグイン | 1.x（`~> 1.1`）   | `rocky8.pkr.hcl` の `required_plugins`。2.0 は受け入れない         |
| QEMU              | Ubuntu 24.04 の apt の版 | `qemu-system-x86`、`qemu-utils`                                  |
| xorriso           | 同上                   | cloud-init の seed（cidata）の ISO を作る                          |
| zip、curl、unzip、openssh-client、ca-certificates | 同上 | 配布物の zip 化、取得、展開、SSH                          |
| Docker            | 指定なし               | ローカルだけで使う                                                 |
| AWS CLI           | 指定なし               | `fetch-s3.sh` を使う場合だけ。ビルダーには入れていない             |
| VirtualBox        | 7.x                    | 利用者が導入する                                                   |

ビルダーへの導入は `scripts/install-builder-deps.sh` だけで管理し、`Dockerfile` と `.gitlab-ci.yml` の両方がこれを呼ぶ。導入物を足すときもこのスクリプトに足す。

### 4.3 ビルド・パッケージング・配布

| 成果物                          | 生成                                | 置き場所 | 再生成の条件                     |
| :------------------------------ | :---------------------------------- | :------- | :------------------------------- |
| qcow2、`manifest.json`          | `./build.sh build`、CI `build-image` | `output/` | VM 定義かプロビジョニングの変更 |
| VDI、`SHA256SUMS`、配布 zip     | `./build.sh dist`、CI `build-image`  | `dist/`  | qcow2 か `dist-src/` の変更      |
| Packer のキャッシュとプラグイン | `packer init`、`packer build`       | `.cache/` | 消せば次回に取得し直す          |

`output/`、`dist/`、`.cache/`、`files/` と `*.qcow2`、`*.vdi`、`*.tar` は `.gitignore` で Git の管理外にする。CI は配布 zip を artifact にしていない。容量の上限を確かめてから、保存先（Package Registry、S3 など）を案件で決める。

### 4.4 CI/CD・品質ゲート

**GitLab CI（`.gitlab-ci.yml`）**

| ジョブ        | ステージ | 内容                                                                   | 失敗の扱い         |
| :------------ | :------- | :--------------------------------------------------------------------- | :----------------- |
| `net-check`   | check    | 外部サイトへの到達性を診断する                                         | 止めない（`allow_failure`） |
| `kvm-check`   | check    | `/dev/kvm`、QEMU のアクセラレーター、CPU・メモリ・ディスク、`packer validate` | 止めない     |
| `docs-check`  | check    | `docs/` と `README.md` の検証（`validate_docs.py`）。`docs/`・`README.md`・検証スクリプトを変えたときだけ動く | パイプラインが失敗 |
| `build-image` | build    | KVM が使えなければ tcg に切り替えてビルドし、`make-dist.sh` まで行う    | パイプラインが失敗 |

`.builder` の `before_script` で、プロキシの解決、案件ごとの値（`project.env`）の読み込み、ビルダーの導入、キャッシュ先と Packer 変数の設定を行う。`build-image` は、`PKR_VAR_login_password` が未設定なら、長いビルドの前に止まる。`kvm-check` の `packer validate` は、未設定なら仮の値で通す。キャッシュのキーは `packer`、対象は `.cache/`。

**GitHub Actions（`.github/workflows/`）**: 文書の検証（`validate-docs.yml`）と Mermaid 図の検証（`validate-mermaid.yml`）。`main` と `develop` への push と PR で、対象ファイルが変わったときに動く。案件を GitLab に置いた場合は動かない。GitLab では、文書の検証だけを `docs-check` が行い、Mermaid 図の検証は行わない（Node と Chromium が要るため。EX-003）。

**品質ゲート**

| ゲートID | 検証種別             | 実行コマンドまたはワークフロー                                                        | 適用条件                                    | 合格基準                                                    |
| :------- | :------------------- | :------------------------------------------------------------------------------------ | :------------------------------------------ | :---------------------------------------------------------- |
| QG-001   | 静的解析（シェル）   | `bash -n build.sh scripts/*.sh`                                                       | シェルスクリプトを変えたとき                | 出力なしで終了コード 0                                      |
| QG-002   | 静的解析（PowerShell） | `dist-src/vm.ps1` を UTF-8 として PowerShell のパーサーで解析する                    | `vm.ps1` を変えたとき                       | パースエラー 0 件                                           |
| QG-003   | 文書の検証           | `python .github/scripts/validate_docs.py docs README.md`、または `validate-docs.yml`、GitLab CI の `docs-check`    | `docs/` か `README.md` を変えたとき         | エラー 0 件（警告は可）                                     |
| QG-004   | 図の検証             | `validate-mermaid.yml`（GitHub のみ）                                                 | Mermaid 図を含む文書を変えたとき            | 全図のレンダリングに成功                                    |
| QG-005   | 実ビルド             | `./build.sh netcheck` → `./build.sh build` → `./build.sh dist`（`PKR_VAR_login_password` を設定しておく）、または CI `build-image` | VM 定義・プロビジョニング・`make-dist.sh` を変えたとき | 各コマンドが 0 で終わり、`dist/` に配布 zip がある |
| QG-006   | 手動確認（配布物）   | [VMT-OP-002](../how-to/VMT-OP-002_配布VM操作手順書.md) の手順を VirtualBox の PC で行う | `dist-src/` か配布物の中身を変えたとき     | install → SSH ログイン → stop → start → remove（N で中止して VM が動いたまま、y で削除）がすべて期待どおり |
| QG-007   | 案件設定の確認       | `bash scripts/check-project.sh`（雛形のままなら `ALLOW_TEMPLATE_MARKERS=1` を付ける）。`make-dist.sh` も、配布物を作る前に実行する | `project.env`、`dist-src/vm.ps1`、`dist-src/README.txt`、`packer/cloud-init/meta-data` を変えたとき | 終了コード 0（案件名・配布 VM の資源・ポート・ログインユーザーが、各ファイルと一致する） |

QG-002 は、Windows PowerShell 5.1 でファイルをそのまま解析すると、BOM が無いため日本語を誤読してエラーになる。UTF-8 として読み込んでから解析するか、PowerShell 7（`pwsh`）を使う。

### 4.5 設定・秘密情報

| 設定                      | 供給元                                                         | 扱い                                                              |
| :------------------------ | :------------------------------------------------------------- | :---------------------------------------------------------------- |
| プロキシ                  | `PROXY_URL`、または `https_proxy` などの実行環境の変数         | リポジトリに書かない。認証付きなら CI/CD 変数を Masked にする。表示は `***@` で伏せる |
| 案件ごとの値              | `project.env`（リポジトリ直下）                                | 案件名、配布 VM の資源、Packer 変数の上書き、`PACKER_VERSION`。環境変数が先に設定されていれば、そちらが優先される。認証情報は書かない（認証情報らしい名前は、読み込み時に止まる） |
| Packer 変数               | 環境変数 `PKR_VAR_<名前>`                                      | コマンドラインに出さない。`proxy_url` と `login_password` は sensitive |
| 配布 VM の初期パスワード  | 環境変数 `PKR_VAR_login_password`（CI では CI/CD 変数を Masked にする） | ファイルに書かない。Packer 変数 `login_password` に既定値を置かず、未設定のビルドは止まる。利用者向けの README.txt には目印 `@@LOGIN_PASSWORD@@` を書き、`make-dist.sh` が配布物を作るときに値へ置き換える。配布先で変更する前提 |
| 社内 CA の証明書          | 環境変数 `EXTRA_CA_CERT`（証明書の PEM のパス。CI では File 型の CI/CD 変数） | 環境ごとに違うため `project.env` には書かない。証明書だけのファイルにする（秘密鍵入りは止まる）。ビルダー（`install-builder-deps.sh`）とビルド用 VM（`provision-base.sh`）の信頼ストアに入り、配布前に `cleanup.sh` が消す |
| ログインユーザー          | `project.env` の `PKR_VAR_login_user`（既定 `rocky`）          | ベースイメージの標準ユーザーに合わせる。`vm.ps1` と README.txt にも同じ名前を書く（`check-project.sh` が確認する） |
| AWS の認証情報            | ローカルは `AWS_PROFILE`、CI は `AWS_ACCESS_KEY_ID` と `AWS_SECRET_ACCESS_KEY` | CI/CD 変数を Masked / Protected にする                  |
| ビルド中だけの SSH パスワード | `rocky8.pkr.hcl` と `cloud-init/user-data.tpl`                 | ビルド用 VM だけで使い、`cleanup.sh` が置き換える                 |

Packer 変数は、ローカルでも CI でも環境変数 `PKR_VAR_<名前>` で上書きできる。`build.sh` はホストにある `PKR_VAR_*` をすべて `-e 変数名` でコンテナへ引き継ぐため、値はコマンドラインに出ない。CI ではジョブの環境変数がそのまま Packer に渡る。`project.env` に書いた `PKR_VAR_*` も、同じ経路（`scripts/project-env.sh`）で渡り、環境変数が先に設定されていればそちらが優先される。

### 4.6 再現性・サプライチェーン

- ベースイメージは URL と SHA256 で固定する。別の版や内部ミラーを使うときは両方を変える。
- Packer 本体は版を固定し、公式の `SHA256SUMS` と照合してから展開する。
- Packer プラグインは 1.x の範囲で更新を受け入れる。監査や再現が必要な案件では厳密に固定し、ビルダーのコンテナイメージもダイジェストで指定する（[設計の考え方](../PRINCIPLES.md)「ぶつかる所」）。
- apt の導入物とゲストの podman は版を固定しない。ゲストの状態は基盤フェーズのログで確認する。
- 配布 zip には `SHA256SUMS` を同梱し、利用者が中身を照合できるようにする。

## 5. 検証方法

| 確認項目                       | 確認方法                                    | 合格条件                                   | 証跡                         |
| :----------------------------- | :------------------------------------------ | :----------------------------------------- | :--------------------------- |
| 外部サイトに到達できる         | `./build.sh netcheck`、CI `net-check`       | 「必須サイトにすべて到達できます」と表示  | 診断の出力                   |
| KVM が使える                   | `./build.sh kvmcheck`、CI `kvm-check`       | `/dev/kvm` があり、アクセラレーターに kvm が出る | 出力                    |
| VM 定義が正しい                | `./build.sh validate`                       | 終了コード 0                               | 出力                         |
| 品質ゲート                     | 4.4 の表                                    | 4.4 の合格基準                             | [VMT-TEST-001](../test/VMT-TEST-001_雛形検証計画・結果報告書.md) |

## 6. 例外・適用差異

| ID     | 対象              | 標準との差異                                        | 理由・制約                                      | 影響                                | 代替対応                                 | 解除条件                                  |
| :----- | :---------------- | :-------------------------------------------------- | :---------------------------------------------- | :---------------------------------- | :--------------------------------------- | :---------------------------------------- |
| EX-001 | CI のビルダー     | Docker のビルダーイメージを使わず、ジョブコンテナへ毎回導入する | Runner で Docker-in-Docker や Registry が使えるとは限らない | ジョブごとに導入時間がかかる | 同じ `install-builder-deps.sh` を使い、環境の差を無くす | Runner で Docker-in-Docker か Registry が使えるようになったとき |
| EX-002 | KVM が無い環境    | tcg（ソフトウェアエミュレーション）でビルドする     | Runner が `/dev/kvm` を渡せない場合がある       | ビルドに数時間かかる                | 警告を出し、SSH 待ちを 90 分に延ばす     | Runner で `/dev/kvm` が使えるようになったとき |
| EX-003 | 図の CI           | GitLab にコピーした案件では、Mermaid 図の検証が動かない（文書の検証は `docs-check` が行う） | 図の検証は Node と Chromium が要り、GitLab のジョブには重い（プロキシ環境では取得に失敗しやすい） | 図が壊れていても CI で検出できない | 図を変えたときは、GitHub 側（または Mermaid の描画環境）で確認する | GitLab CI に図の検証ジョブを足したとき |

## 7. 関連文書

- **構築手順**: [VMT-OP-001 イメージビルド・配布物作成手順書](../how-to/VMT-OP-001_イメージビルド・配布物作成手順書.md)
- **設計書**: [VMT-BD-001 基本設計書](../design/VMT-BD-001_基本設計書.md)
- **運用・テスト**: [VMT-OP-002 配布VM操作手順書](../how-to/VMT-OP-002_配布VM操作手順書.md)、[VMT-TEST-001 雛形検証計画・結果報告書](../test/VMT-TEST-001_雛形検証計画・結果報告書.md)

## 8. 作成完了チェック

- [x] `document_role`、`ssot_scope`、`status`、`owner`をFrontmatterへ設定した。
- [x] 目的、対象範囲、対象外、ハード要件・制約を記載した。
- [x] 必要な環境要素だけを選択し、不要な項目を無理に追加していない。
- [x] 品質ゲートを採用する場合は、ゲートID・実行方法・適用条件・合格基準を4.4に記載した。
- [x] 検証方法と合格条件を記載した。
- [x] 標準から外れる場合は、理由・影響・代替対応・解除条件を記録した。
- [x] セットアップ手順書、設計書、運用・テスト文書への参照を設定した。
- [x] 秘密情報や利用者固有の認証情報を記載していない。

## 9. 改訂履歴 (Change Log)

| 版数    | 改訂日     | 変更者             | 変更内容・変更理由 (Why)                       |
| :------ | :--------- | :----------------- | :--------------------------------------------- |
| Rev.1.0 | 2026-12-02 | プロジェクトチーム | 新規作成（初版制定）。実装から環境の条件を起こした |
| Rev.1.1 | 2026-12-03 | プロジェクトチーム | ローカルでも `PKR_VAR_*` で Packer 変数を上書きできるようにした（#4） |
| Rev.1.2 | 2026-12-03 | プロジェクトチーム | `project.env`、初期パスワードの渡し方、品質ゲート QG-007（案件設定の確認）を追加（#3） |
| Rev.1.3 | 2026-12-03 | プロジェクトチーム | GitLab CI の `docs-check` を追加し、EX-003 を縮小。対応しない環境（x86_64 以外、podman を使わない案件）を制約に明記（#11） |
| Rev.1.4 | 2026-12-03 | プロジェクトチーム | ログインユーザーと、社内 CA（`EXTRA_CA_CERT`）の扱い、ベース OS を変える手順を追加（#8、#10） |
