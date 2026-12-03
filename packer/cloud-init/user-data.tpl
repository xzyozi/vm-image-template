#cloud-config
# ビルド中の SSH 接続用。cleanup.sh がパスワードを login_password に置き換える。
# このファイルは、packer/rocky8.pkr.hcl が templatefile で読み込む。下の login_user は Packer 変数 login_user
# （コメントの中の $${} は、そのまま文字として出る）
ssh_pwauth: true
chpasswd:
  expire: false
  users:
    - name: ${login_user}
      password: packer-build
      type: text
