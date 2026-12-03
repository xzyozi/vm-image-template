---
title: "イメージビルド・配布物作成手順書"
document_type: "operation_procedure"
document_number: "VMT-OP-001"
document_role: "procedure"
ssot_scope: "operation"
status: "draft"
version: "1.3"
created_at: "2026-12-02"
updated_at: "2026-12-03"
author: "プロジェクトチーム"
owner: "プロジェクトチーム"
purpose: "開発者がローカル（WSL2）または GitLab CI で VM イメージをビルドし、配布 zip を作るまでの操作と、失敗したときの対応を示すため"
related_documents:
  - "ドキュメントガバナンス（相対パス: ../README.md）"
  - "VMT-ENV-001 環境・開発基盤仕様書（相対パス: ../setup/VMT-ENV-001_環境・開発基盤仕様書.md）"
  - "VMT-DD-001 イメージビルド詳細設計書（相対パス: ../design/VMT-DD-001_イメージビルド詳細設計書.md）"
  - "VMT-DD-002 配布物生成詳細設計書（相対パス: ../design/VMT-DD-002_配布物生成詳細設計書.md）"
---

# 運用手順書
**VM イメージのビルドと配布 zip の作成（開発者向け）**

---

## 1. 目的・対象範囲

- **目的**: `output/*.qcow2` と `dist/<名前>-virtualbox.zip` を作る。
- **対象**: ローカル（WSL2 + Docker）での `build.sh` の操作、GitLab CI の実行。
- **対象外**: 新しい案件の立ち上げ（`TEMPLATE:` の埋め方は `AGENTS.md` と `README.md`）、利用者 PC での操作（[VMT-OP-002](./VMT-OP-002_配布VM操作手順書.md)）、配布 zip の保管と配布。
- **実施タイミング**: VM 定義、プロビジョニング、`dist-src/` を変えたとき。

## 2. 前提条件・注意事項

- **実行者・必要権限**: 開発者。WSL2 上で Docker を使え、docker グループと kvm の権限がある。CI では Runner がジョブコンテナに `/dev/kvm` を渡せる。
- **事前確認**: [VMT-ENV-001](../setup/VMT-ENV-001_環境・開発基盤仕様書.md) の 2章の条件（外部サイト、ディスクの空き）。
- **停止・中断条件**: `netcheck` で必須サイトに到達できない、`kvmcheck` で KVM が使えない（tcg で進めるなら数時間かかることを了承する）。
- **安全上の注意**:
  - プロキシの値や認証情報をファイルに書かない。実行環境の変数で渡す。
  - 配布 VM の初期パスワード（`PKR_VAR_login_password`）は、`project.env` にも書かない。`build` と `dist` に同じ値を渡す（一致かどうかは `make-dist.sh` から確認できない）。
  - `build` は開始時に `output/` を、`dist` は `dist/` を削除する。残したい成果物は先に移す。
  - 雛形のままの `dist-src/` で配布物を作らない。雛形自体の動作確認だけ `ALLOW_TEMPLATE_MARKERS=1` を使う。

## 3. 手順

### 3.1 ローカル（WSL2）

最初に、`project.env` に案件名と配布 VM の資源を書き、初期パスワードを環境変数で渡す。

```bash
export PKR_VAR_login_password='...'   # 配布 VM の初期パスワード（ファイルには書かない）
bash scripts/check-project.sh         # project.env と vm.ps1・README.txt・meta-data の値が一致しているか（雛形のままなら ALLOW_TEMPLATE_MARKERS=1）
```

SSL 検査をしているプロキシの環境では、社内 CA の証明書（PEM）のパスを渡す。ビルダーとビルド用 VM に入り、配布 VM には残らない。

```bash
export EXTRA_CA_CERT=/path/to/corp-ca.pem   # 証明書だけのファイル（秘密鍵が入っていると止まる）
```

プロキシが必要な環境では、先に設定する（どちらか一方でよい）。

```bash
export PROXY_URL=http://proxy.example.com:8080   # 例。実際の値は環境に合わせる
# または既存の https_proxy / http_proxy をそのまま使う
```

| No. | 操作・確認内容                     | 期待結果                                                                  | 異常時の対応                                                                 |
| :-- | :--------------------------------- | :------------------------------------------------------------------------ | :--------------------------------------------------------------------------- |
| 1   | `./build.sh netcheck`              | 「必須サイトにすべて到達できます」と表示され、終了コード 0                | 表示された原因に従う。プロキシが必要なら `PROXY_URL`、証明書エラー（SSL 検査）なら `EXTRA_CA_CERT` で社内 CA の証明書を渡す |
| 2   | `./build.sh kvmcheck`              | `/dev/kvm` が表示され、アクセラレーターの一覧に `kvm` がある              | docker グループと kvm の権限を確認する。使えなければ `ACCELERATOR=tcg` で続ける |
| 3   | `./build.sh validate`              | 終了コード 0                                                              | Packer のエラーに従って `packer/rocky8.pkr.hcl` を直す                       |
| 4   | `./build.sh build`                 | `[disk]` 行で空きが足りている。最後に `output/` の qcow2 と `manifest.json` が表示される | ディスク不足なら容量を空ける。SSH 待ちの時間切れなら KVM の有無を確認する。プロビジョニングの失敗はログの `✗` 行を見る |
| 5   | ログの「基盤フェーズ結果」を確認   | OS、podman、タイムゾーン、ロケール、`podman-restart.service`、ネットワークが期待どおり | `provision-base.sh` の `TEMPLATE:` の値を確認する                     |
| 6   | `./build.sh dist`                  | `dist/` に `vm.vdi`、`SHA256SUMS`、配布 zip ができ、成果物サイズが表示される。README.txt の初期パスワードが、値に置き換わる | 雛形マーカーの残りなら `dist-src/` を埋める。`check-project.sh` の NG は、表示された値を `project.env` と `vm.ps1`・README.txt・`meta-data` で揃える。初期パスワードが未設定なら環境変数で渡す。bat の日本語なら ASCII に直す |
| 7   | 成果物サイズの値を `dist-src/README.txt` のディスク空きの記載に反映する | 利用者向けの必要容量が実測と合う                     | 値が変わったら手順 6 をやり直す                                              |

便利な環境変数（詳細は [VMT-DD-001](../design/VMT-DD-001_イメージビルド詳細設計書.md) の 2.3）:

```bash
PACKER_LOG=1 ./build.sh build        # Packer の詳細ログ
NEED_GB=20 ./build.sh build          # ディスクの必要量を変える
FORCE=1 ./build.sh build             # 空きが足りなくても続ける（非推奨）
SUMMARY_ONLY=1 ./build.sh dist       # 既にある成果物のサイズ表示だけ
ALLOW_TEMPLATE_MARKERS=1 ./build.sh dist   # 雛形自体の動作確認だけ
PKR_VAR_cpus=8 PKR_VAR_timezone=UTC ./build.sh build   # Packer 変数を上書きする（CI と同じ）
bash scripts/check-project.sh       # 案件設定の食い違いだけを確認する（ビルドしない）
```

### 3.2 アプリフェーズの入力ファイルを S3 から取得する（任意）

```bash
AWS_PROFILE=<プロファイル名> S3_BUCKET=<バケット> S3_PREFIX=<プレフィックス> ./scripts/fetch-s3.sh
```

`files/` に取得される。`packer/rocky8.pkr.hcl` のアプリ用 provisioner を有効にしてから手順 4 を行う。

### 3.3 GitLab CI

| No. | 操作・確認内容                                         | 期待結果                                                         | 異常時の対応                                                         |
| :-- | :----------------------------------------------------- | :--------------------------------------------------------------- | :------------------------------------------------------------------- |
| 1   | CI/CD 変数 `PKR_VAR_login_password`（配布 VM の初期パスワード。Masked）を設定する。必要なら `PROXY_URL`（Masked）と、SSL 検査の環境では `EXTRA_CA_CERT`（Type: File。社内 CA の証明書 PEM）も設定する | 変数一覧にある | 初期パスワードが未設定だと、`build-image` は最初に止まる。認証情報を含む場合は必ず Masked にする |
| 2   | パイプラインを実行し、`net-check` の結果を見る         | 必須サイトがすべて OK                                            | 失敗してもパイプラインは止まらない。結果を見て変数を直す             |
| 3   | `kvm-check` の結果を見る                               | `/dev/kvm` があり、`packer validate` が成功                      | Runner の `config.toml` に `devices = ["/dev/kvm"]` があるか管理者に確認する |
| 4   | `build-image` の結果を見る                             | `accelerator=kvm`、所要時間、`output/` と配布物のサイズが表示される | `accelerator=tcg` なら KVM が使えていない。5 時間で打ち切られる     |

`build-image` は配布 zip を artifact にしていない。保管先は案件で決める。

## 4. 補足・例外

| ID     | 対象手順     | 標準との差異                          | 理由・制約                             | 影響                       | 代替対応                                   | 解除条件                    |
| :----- | :----------- | :------------------------------------ | :------------------------------------- | :------------------------- | :----------------------------------------- | :-------------------------- |
| EX-001 | 3.1 No.2〜4  | KVM が無いため tcg でビルドする       | WSL や Runner で `/dev/kvm` が使えない | 数時間かかる               | `ACCELERATOR=tcg`。SSH 待ちを延ばす（`PKR_VAR_ssh_timeout`） | KVM が使えるようになったとき |
| EX-002 | 3.1 No.6     | マーカーが残ったまま配布物を作る      | 雛形自体の動作確認                     | 利用者向けの説明が未記入   | `ALLOW_TEMPLATE_MARKERS=1`。作った zip は配らない | 案件向けに埋めたとき        |

## 5. 関連文書

- **環境・開発基盤仕様**: [VMT-ENV-001](../setup/VMT-ENV-001_環境・開発基盤仕様書.md)
- **設計書**: [VMT-DD-001](../design/VMT-DD-001_イメージビルド詳細設計書.md)、[VMT-DD-002](../design/VMT-DD-002_配布物生成詳細設計書.md)
- **テスト記録**: [VMT-TEST-001](../test/VMT-TEST-001_雛形検証計画・結果報告書.md)

## 6. 作成完了チェック

- [x] `document_role`、`ssot_scope`、`status`、`owner`をFrontmatterへ設定した。
- [x] 目的、対象範囲、対象外、実施タイミングを記入した。
- [x] 実行者、必要権限、事前確認、中断条件を記入した。
- [x] 各手順に操作内容、期待結果、異常時の対応を記入した。
- [x] 不要な監視・バックアップ・エスカレーション項目を無理に追加していない。
- [x] 標準手順から外れる場合は、理由・影響・代替対応・解除条件を記録した。
- [x] 関連する正本文書への相対リンクを設定した。
- [x] 秘密情報そのもの、固定パス、利用者固有の認証情報を記載していない。

## 7. 改訂履歴 (Change Log)

| 版数    | 改訂日     | 変更者             | 変更内容・変更理由 (Why) |
| :------ | :--------- | :----------------- | :----------------------- |
| Rev.1.0 | 2026-12-02 | プロジェクトチーム | 新規作成（初版制定）     |
| Rev.1.1 | 2026-12-03 | プロジェクトチーム | `PKR_VAR_*` による Packer 変数の上書き例を追加（#4、#5） |
| Rev.1.2 | 2026-12-03 | プロジェクトチーム | `project.env` の編集、初期パスワードの環境変数、`check-project.sh` を手順に追加（#3） |
| Rev.1.3 | 2026-12-03 | プロジェクトチーム | 社内 CA（`EXTRA_CA_CERT`）を手順に追加（#10） |
