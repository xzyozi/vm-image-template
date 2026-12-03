【TEMPLATE: 製品名】 仮想マシン（VirtualBox 用）
=====================================

■ 必要なもの
  - VirtualBox 7.x（https://www.virtualbox.org/）
  - メモリ 【TEMPLATE: 8】GB 以上のPCを推奨（VM に 【TEMPLATE: 4】GB を割り当てます）
  - ディスク空き 【TEMPLATE: zip + 展開した vm.vdi + 取り込み後のコピーの合計】GB 以上

■ 使い方（zip を展開したフォルダで操作）
  1. install.bat をダブルクリック
       → VM の作成・ディスク取り込み・ポート設定・起動までを自動で行います。
  2. 画面に表示される接続情報に従ってアクセス

  その他:
    start.bat   … 停止中の VM を起動
    stop.bat    … VM を安全に停止
    status.bat  … 状態とポート設定の表示
    remove.bat  … 確認のうえ VM を削除（同梱の vm.vdi は残ります）

■ ポート
  【TEMPLATE: vm.ps1 の $PortDefs と揃える】
  | 用途 | PC 側ポート | 備考                        |
  | Web  | 8080        | http://localhost:8080/      |
  | SSH  | 2222        | ssh -p 2222 rocky@localhost |
  既定ではこのPCからのみ接続できます（127.0.0.1 にバインド）。

■ ポートや資源を変更したい場合（PowerShell で実行）
  .\vm.ps1 -Action install -Ports "web=18080,ssh=12222"
  .\vm.ps1 -Action install -MemoryMB 8192 -Cpus 4
  .\vm.ps1 -Action install -Public      （他のPCからも接続可能にする）

  他のプログラム／他の VirtualBox VM とポートが重なる場合は、
  実行時にエラーで知らせますので、空いているポートを指定してください。

■ ログイン情報（SSH）
  ユーザー: rocky / 初期パスワード: 【TEMPLATE: packer 変数 login_password の値】
  ※ 初回ログイン後に passwd で変更してください。
    特に -Public で導入した場合は、同じネットワークの誰でもログインできる状態になります。

■ トラブルシューティング
  - 「VirtualBox が見つかりません」 … VirtualBox をインストールしてください。
  - 「ポートは使用中です」          … 上記のとおり別ポートを指定してください。
  - 起動確認がタイムアウト          … VirtualBox マネージャーで VM の画面を確認してください。
    （ホストで Hyper-V / WSL2 / 仮想化ベースのセキュリティが有効だと動作が遅くなることがあります）
  - 作り直したい                    … remove.bat → install.bat
