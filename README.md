# vm-image-template

Linux VM イメージ（Rocky Linux 8 + podman）を **Packer + QEMU/KVM** で自動ビルドし、VirtualBox 利用者向けの配布物（VDI + 管理スクリプトの zip）を作る雛形です。案件ごとにコピーして使います。

- 設計の考え方: [docs/PRINCIPLES.md](docs/PRINCIPLES.md)
- 設計書・手順書・文書の規約: [docs/README.md](docs/README.md)（用語は [CONTEXT.md](CONTEXT.md)）
- AI エージェント向けの作業手順: [AGENTS.md](AGENTS.md)

雛形のままでも、基盤部分（podman 入りの Rocky 8）だけの VM をビルドできます。

## 使い方

```bash
./build.sh netcheck   # 必要な外部サイトへ到達できるか（失敗は原因を分類して表示）
./build.sh kvmcheck   # コンテナ内から KVM が使えるか
./build.sh validate   # packer validate
./build.sh build      # ビルド → output/*.qcow2
./build.sh dist       # 配布物 → dist/<名前>-virtualbox.zip
```

必要なもの: Docker、`/dev/kvm`（docker グループ + kvm 権限）。WSL2 で動作を想定しています。

雛形のまま `dist` を試すときは、`ALLOW_TEMPLATE_MARKERS=1 ./build.sh dist` とします（`dist-src/` の埋め忘れ確認を警告だけにします）。

## 新しい案件での使い方

1. このリポジトリをコピーする。
2. 変更箇所を一覧する: `grep -rn "TEMPLATE:" --exclude-dir=.git --exclude='*.md' .`
3. 各箇所を埋めて、マーカーを消す。主な箇所は次のとおりです。
   - `packer/rocky8.pkr.hcl`: 出力名、ビルド用 VM の資源、初期パスワード、タイムゾーン・ロケール・コンテナネットワーク名
   - `packer/cloud-init/meta-data`: ホスト名
   - `dist-src/vm.ps1`: VM 名、配布先 VM の資源、転送するポート（`$PortDefs`）
   - `dist-src/README.txt`: 利用者向けの説明
   - `scripts/make-dist.sh`: 配布 zip の名前
   - `.gitlab-ci.yml`: Runner のタグ
4. `scripts/provision-app.sh` にアプリの導入を書き、`packer/rocky8.pkr.hcl` のアプリ用 provisioner を有効にする。
5. 下の「案件固有の判断」を書く。

## 構成

```
Dockerfile                      ローカル用ビルダー（中身は install-builder-deps.sh）
build.sh                        ローカルの入口（Docker 経由で packer / make-dist を実行）
.gitlab-ci.yml                  CI（net-check / kvm-check / build-image）
packer/rocky8.pkr.hcl           VM 定義
packer/cloud-init/              ビルド用 SSH 接続のための seed
scripts/install-builder-deps.sh ビルダーへの導入（Dockerfile と CI で共通。Packer はチェックサム照合）
scripts/proxy-env.sh            プロキシを実行環境から拾う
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
.github/                        文書の検証（GitHub Actions。ビルドの CI とは別）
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
- プロキシが SSL 検査をしている環境では、社内 CA をビルダーと VM に入れる必要があります（雛形では未対応）。

## 案件固有の判断

`docs/PRINCIPLES.md` の「ぶつかる所」で、雛形の既定と違う選択をしたら、ここに1行ずつ書きます。

- （例）完成品のイメージを配る ↔ 初回起動時に構築する: 初回起動時に構築する。DB の中身をイメージに含めないため。
