# =============================================================================
# Rocky Linux 8 + podman の VM イメージ（Packer qemu builder / KVM）
#
# 実行: ./build.sh build（Docker 内で packer init && packer build）
# 変数は -var のほか、環境変数 PKR_VAR_<変数名> でも渡せる（build.sh / CI はこちらを使う）。
#
# 流れ: cloud-init 完了待ち → provision-base.sh（共通）→ provision-app.sh（案件固有・既定は無効）
#       → cleanup.sh（配布用の後始末）
# =============================================================================

packer {
  required_plugins {
    qemu = {
      # 1.x の範囲で更新を受け入れる（2.0 の非互換変更は入れない）
      version = "~> 1.1"
      source  = "github.com/hashicorp/qemu"
    }
  }
}

# ---------- 変数 ----------
# ベースイメージの既定値。別の版や内部ミラーを使う場合は、このファイルではなく project.env の
# PKR_VAR_base_image_url と PKR_VAR_base_image_checksum で上書きする（URL とチェックサムは両方変える）
variable "base_image_url" {
  type    = string
  default = "https://dl.rockylinux.org/pub/rocky/8/images/x86_64/Rocky-8-GenericCloud-Base-8.10-20240528.0.x86_64.qcow2"
}

variable "base_image_checksum" {
  type    = string
  default = "sha256:e56066c58606191e96184de9a9183a3af33c59bcbd8740d8b10ca054a7a89c14"
}

# ビルド用 VM の資源の既定値。案件では project.env の PKR_VAR_cpus などで上書きする
# （配布先の VM 資源は project.env の DIST_VM_* と dist-src/vm.ps1）
variable "cpus" {
  type    = number
  default = 4
}

variable "memory" {
  type        = number
  default     = 4096
  description = "ビルド用 VM のメモリ(MB)"
}

variable "disk_size" {
  type        = string
  default     = "60G"
  description = "仮想ディスクサイズ。qcow2 は sparse なので実ファイルは使用量分のみ"
}

variable "accelerator" {
  type        = string
  default     = "kvm"
  description = "kvm / tcg(KVM 無し。極端に遅い)"
}

variable "ssh_timeout" {
  type        = string
  default     = "20m"
  description = "VM 起動後の SSH 待ち時間。tcg では起動が非常に遅いので長くする"
}

variable "proxy_url" {
  type      = string
  default   = ""
  sensitive = true # 認証情報(user:pass@)を含む場合があるためログに出さない
}

variable "no_proxy" {
  type    = string
  default = "localhost,127.0.0.1"
}

# OS の基本設定とコンテナネットワーク名の既定値（provision-base.sh / provision-app.sh に渡す）。
# 案件では project.env の PKR_VAR_timezone などで上書きする
variable "timezone" {
  type    = string
  default = "Asia/Tokyo"
}

variable "locale" {
  type    = string
  default = "ja_JP.UTF-8"
}

variable "network_name" {
  type        = string
  default     = "app_net"
  description = "podman のコンテナネットワーク名。基盤とアプリの両フェーズで同じ値を使う"
}

# 配布 VM に SSH でログインするユーザー。ベースイメージの標準ユーザーに合わせる
# （Rocky Linux は rocky、AlmaLinux は almalinux）。ベース OS を変えるときは、案件では project.env の
# PKR_VAR_login_user で上書きする。dist-src/vm.ps1 の ssh の接続表示と dist-src/README.txt にも同じ名前を書く
variable "login_user" {
  type        = string
  default     = "rocky"
  description = "配布 VM の SSH ログインユーザー。cloud-init、ビルド中の SSH 接続、cleanup.sh で使う"
}

# 配布イメージの初期パスワード（login_user のパスワード）。認証情報なので、既定値を置かず、ファイルにも書かない。
# 環境変数 PKR_VAR_login_password（CI/CD 変数、または手元の export）で渡す。未設定のビルドは Packer が止まる。
# 利用者向けの dist-src/README.txt には、同じ値を make-dist.sh が配布物を作るときに差し込む
variable "login_password" {
  type        = string
  sensitive   = true
  description = "VirtualBox には cloud-init のデータソースが無いため、イメージに焼き込む。配布先で変更する前提"
}

# 社内 CA（SSL 検査のあるプロキシの環境）の証明書。PEM ファイルのパス。空なら何もしない。
# build.sh と CI は、環境変数 EXTRA_CA_CERT のファイルを、この変数（PKR_VAR_extra_ca_cert）に渡す（scripts/project-env.sh）。
# 証明書はビルド用 VM の信頼ストアに入れ（provision-base.sh）、配布する前に消す（cleanup.sh）
variable "extra_ca_cert" {
  type        = string
  default     = ""
  description = "社内 CA の証明書（PEM）のパス。ビルド用 VM の dnf と podman が証明書エラーにならないようにする"
}

locals {
  # PEM は複数行なので、base64 の 1 行にして環境変数で渡す（改行を含む値を、シェルの引数に載せないため）
  extra_ca_b64 = var.extra_ca_cert == "" ? "" : base64encode(file(var.extra_ca_cert))
}

variable "output_directory" {
  type    = string
  default = "output"
}

# 出力ファイル名。build.sh と CI は、project.env の案件名から <案件名>-base.qcow2 を渡す
# （scripts/project-env.sh）。ここの値は、それを使わずに packer を直接実行したときの既定値
variable "image_name" {
  type    = string
  default = "app-vm-base.qcow2"
}

# ---------- ソース ----------
source "qemu" "rocky8" {
  # ベース: Rocky 公式 GenericCloud (qcow2)。ISO インストールではなく disk_image 方式
  iso_url      = var.base_image_url
  iso_checksum = var.base_image_checksum
  disk_image   = true

  vm_name          = var.image_name
  output_directory = var.output_directory
  format           = "qcow2"
  disk_size        = var.disk_size
  disk_compression = true

  accelerator    = var.accelerator
  cpus           = var.cpus
  memory         = var.memory
  headless       = true
  net_device     = "virtio-net"
  disk_interface = "virtio"
  disk_discard   = "unmap"

  # cloud-init NoCloud seed（ラベル cidata の ISO として接続される）。
  # user-data は、ユーザー名（login_user）を渡すため templatefile で作る（cd_content）。meta-data はそのまま置く
  cd_files = ["${path.root}/cloud-init/meta-data"]
  cd_content = {
    "user-data" = templatefile("${path.root}/cloud-init/user-data.tpl", { login_user = var.login_user })
  }
  cd_label = "cidata"

  # ビルド中だけ使う一時パスワード（cleanup.sh が login_password に置き換える）
  communicator = "ssh"
  ssh_username = var.login_user
  ssh_password = "packer-build"
  ssh_timeout  = var.ssh_timeout

  shutdown_command = "sudo shutdown -P now"
}

# ---------- ビルド ----------
build {
  name    = "vm-base"
  sources = ["source.qemu.rocky8"]

  # cloud-init（ユーザー作成・growpart）完了待ち
  provisioner "shell" {
    inline = ["sudo cloud-init status --wait || true"]
  }

  # ---- 基盤: どの案件でも共通（podman / OS 基本設定 / コンテナネットワーク） ----
  provisioner "shell" {
    # {{ .Vars }} が無いと environment_vars が渡らない（Packer の仕様）
    execute_command = "{{ .Vars }} sudo -E bash -eu '{{ .Path }}'"
    environment_vars = [
      "PROVISION_PROXY_URL=${var.proxy_url}",
      "PROVISION_NO_PROXY=${var.no_proxy}",
      "TIMEZONE=${var.timezone}",
      "LOCALE=${var.locale}",
      "NETWORK_NAME=${var.network_name}",
      "EXTRA_CA_B64=${local.extra_ca_b64}",
    ]
    scripts = ["${path.root}/../scripts/provision-base.sh"]
  }

  # ---- アプリ: 案件固有（TEMPLATE: 実装したらコメントを外す） ----------------
  # 入力ファイルが必要な場合: ① ホストで files/ に置く（例: scripts/fetch-s3.sh）
  #                          ② VM の /mnt/shared_files に upload ③ provision-app.sh を実行
  #
  # provisioner "shell" {
  #   inline = ["sudo mkdir -p /mnt/shared_files && sudo chown ${var.login_user} /mnt/shared_files"]
  # }
  #
  # provisioner "file" {
  #   source      = "${path.root}/../files/"
  #   destination = "/mnt/shared_files/"
  # }
  #
  # provisioner "shell" {
  #   execute_command  = "{{ .Vars }} sudo -E bash -eu '{{ .Path }}'"
  #   environment_vars = [
  #     "PROVISION_PROXY_URL=${var.proxy_url}",
  #     "PROVISION_NO_PROXY=${var.no_proxy}",
  #     "NETWORK_NAME=${var.network_name}",
  #   ]
  #   scripts = ["${path.root}/../scripts/provision-app.sh"]
  #   timeout = "2h"   # 大きなイメージの load に備える
  # }
  # ------------------------------------------------------------------------

  # ---- 配布用クリーンアップ ----
  provisioner "shell" {
    execute_command  = "{{ .Vars }} sudo -E bash -eu '{{ .Path }}'"
    environment_vars = ["VM_LOGIN_USER=${var.login_user}", "VM_LOGIN_PASSWORD=${var.login_password}"]
    scripts          = ["${path.root}/../scripts/cleanup.sh"]
  }

  # 検証用メタ情報（ビルド結果の記録）
  post-processor "manifest" {
    output     = "${var.output_directory}/manifest.json"
    strip_path = true
  }
}
