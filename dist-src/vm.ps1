<#
.SYNOPSIS
  配布 VM を VirtualBox に取り込み、起動・停止・削除を行う。

.DESCRIPTION
  VBoxManage を使って、同梱の VDI から VM を作成し、NAT ポートフォワードを設定して起動する。
  Vagrant は不要。通常は同梱の install.bat / start.bat / stop.bat / status.bat / remove.bat から実行する。

.PARAMETER Action
  install : VM を作成して起動する（初回）
  start   : 停止中の VM を起動する
  stop    : VM を ACPI シャットダウンする（応答しなければ強制停止）
  status  : VM の状態とポート割り当てを表示する
  remove  : 確認のうえ VM を削除する（VM 内のディスクも削除。同梱の VDI は残る）

.PARAMETER Ports
  install 時のホスト側ポートの変更。"名前=ポート" をカンマ区切りで指定する。
  名前はスクリプト内の $PortDefs の Name。例: -Ports "web=18080,ssh=12222"

.EXAMPLE
  .\vm.ps1 -Action install
  .\vm.ps1 -Action install -Ports "web=18080,ssh=12222" -MemoryMB 8192
#>
[CmdletBinding()]
param(
    [ValidateSet('install', 'start', 'stop', 'status', 'remove')]
    [string]$Action = 'install',

    # TEMPLATE: VM 名（VirtualBox 上の表示名）。project.env の PROJECT_NAME と同じにする
    # （食い違うと make-dist.sh が止まる。scripts/check-project.sh は、この行の書式を読み取る）
    [string]$VmName   = 'app-vm',
    [string]$DiskFile = '',             # 既定: スクリプトと同じフォルダの vm.vdi

    # TEMPLATE: VM に割り当てる資源。project.env の DIST_VM_MEMORY_MB・DIST_VM_CPUS と同じにする
    # （README.txt の「VM に N GB を割り当てます」とも揃える。食い違うと make-dist.sh が止まる）
    [int]$MemoryMB    = 4096,
    [int]$Cpus        = 2,

    [string]$Ports    = '',

    # 付けると同一ネットワークの他PCからもアクセス可能（既定はこのPCのみ = 127.0.0.1）
    [switch]$Public,

    # 付けると GUI 画面付きで起動（既定はバックグラウンド）
    [switch]$Gui,

    [int]$BootTimeoutSec = 300
)

# TEMPLATE: 転送するポート。
#   Name      : VirtualBox のルール名（英数字。-Ports の指定にも使う）
#   Label     : 表示名
#   HostPort  : 利用者 PC 側の既定ポート（-Ports で変更可）
#   GuestPort : VM 内のポート（provision-app.sh の podman run -p と揃える）
#   Hint      : 接続方法の表示（{0} = ホスト名、{1} = ポート）
#   'ssh' は起動確認に使うため必須。
#   README.txt のポート表に、各行の Label と HostPort（| 表示名 | PC 側ポート | ...）を書く。
#   食い違うと make-dist.sh が止まる。1 行に 1 項目、Label と HostPort をこの順で書く書式を保つ。
#   ssh の Hint には、ログインユーザー（project.env の PKR_VAR_login_user。既定は rocky）を、
#   「ユーザー名@{0}」の形で書く。README.txt の「ユーザー:」とも揃える。食い違うと make-dist.sh が止まる。
$PortDefs = @(
    [pscustomobject]@{ Name = 'web'; Label = 'Web'; HostPort = 8080; GuestPort = 8080; Hint = 'http://{0}:{1}/' }
    [pscustomobject]@{ Name = 'ssh'; Label = 'SSH'; HostPort = 2222; GuestPort = 22;   Hint = 'ssh -p {1} rocky@{0}' }
)

$ErrorActionPreference = 'Stop'
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
if (-not $DiskFile) { $DiskFile = Join-Path $scriptDir 'vm.vdi' }

# ---------- ユーティリティ ----------
function Write-Step($msg) { Write-Host "[$((Get-Date).ToString('HH:mm:ss'))] $msg" -ForegroundColor Cyan }
function Write-Ok($msg)   { Write-Host "  OK: $msg" -ForegroundColor Green }
function Write-Warn2($msg){ Write-Host "  注意: $msg" -ForegroundColor Yellow }
function Fail($msg)       { Write-Host "  エラー: $msg" -ForegroundColor Red; exit 1 }

function Get-PortDef([string]$name) {
    return $PortDefs | Where-Object { $_.Name -eq $name } | Select-Object -First 1
}

if (-not (Get-PortDef 'ssh')) { Fail "`$PortDefs に 'ssh' がありません（起動確認に使います）。" }

# -Ports "web=18080,ssh=12222" を $PortDefs の HostPort に反映する
function Set-PortOverrides([string]$spec) {
    foreach ($item in ($spec -split ',')) {
        $item = $item.Trim()
        if (-not $item) { continue }
        $kv = $item -split '=', 2
        $def = Get-PortDef $kv[0].Trim()
        if (-not $def) {
            Fail "ポート名 '$($kv[0].Trim())' はありません。使える名前: $(($PortDefs | ForEach-Object { $_.Name }) -join ', ')"
        }
        $p = 0
        if ($kv.Count -ne 2 -or -not [int]::TryParse($kv[1].Trim(), [ref]$p) -or $p -lt 1 -or $p -gt 65535) {
            Fail "ポート指定 '$item' が不正です。例: -Ports `"web=18080,ssh=12222`""
        }
        $def.HostPort = $p
    }
}

function Find-VBoxManage {
    $cmd = Get-Command VBoxManage.exe -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    $candidates = @(
        "$env:ProgramFiles\Oracle\VirtualBox\VBoxManage.exe",
        "${env:ProgramFiles(x86)}\Oracle\VirtualBox\VBoxManage.exe"
    )
    try {
        $dir = (Get-ItemProperty 'HKLM:\SOFTWARE\Oracle\VirtualBox' -ErrorAction Stop).InstallDir
        if ($dir) { $candidates += (Join-Path $dir 'VBoxManage.exe') }
    } catch {}
    foreach ($c in $candidates) { if (Test-Path $c) { return $c } }
    return $null
}

$script:VBox = Find-VBoxManage
if (-not $script:VBox) {
    Fail "VirtualBox が見つかりません。https://www.virtualbox.org/ から VirtualBox 7.x をインストールしてください。"
}

# VBoxManage 実行ラッパー（失敗したら例外にする）
function Invoke-VBox {
    # PS 5.1 では Stop のまま native の stderr を 2>&1 で受けると例外になるため一時的に Continue
    $ErrorActionPreference = 'Continue'
    $out = & $script:VBox @args 2>&1
    if ($LASTEXITCODE -ne 0) {
        throw "VBoxManage $($args -join ' ') が失敗しました (exit $LASTEXITCODE):`n$($out -join "`n")"
    }
    return $out
}

function Test-VmExists {
    $list = & $script:VBox list vms 2>$null
    return [bool]($list | Select-String -SimpleMatch "`"$VmName`"")
}

function Get-VmState {
    $info = & $script:VBox showvminfo $VmName --machinereadable 2>$null
    $line = $info | Select-String '^VMState="(.+)"$'
    if ($line) { return $line.Matches[0].Groups[1].Value }
    return 'unknown'
}

# 既存 VM に設定済みのポートフォワードを読み取り、$PortDefs を実際の値に合わせる
# （install 時に非既定ポートを指定した場合でも、start/status は引数なしで正しく動く）
function Sync-PortsFromVm {
    $info = & $script:VBox showvminfo $VmName --machinereadable 2>$null
    foreach ($m in ($info | Select-String '^Forwarding\(\d+\)="([^,]*),[^,]*,([^,]*),(\d+),[^,]*,(\d+)"')) {
        $g = $m.Matches[0].Groups
        $def = Get-PortDef $g[1].Value
        if ($def) { $def.HostPort = [int]$g[3].Value }
        if ($g[2].Value -eq '0.0.0.0') { $script:Public = [switch]$true }
    }
}

# 他の VM が使用しているホストポートを列挙（VirtualBox 内の衝突検知）
function Get-VBoxUsedHostPorts {
    $used = @{}
    foreach ($line in (& $script:VBox list vms 2>$null)) {
        if ($line -match '^"(.+)" \{') {
            $name = $Matches[1]
            if ($name -eq $VmName) { continue }
            foreach ($r in (& $script:VBox showvminfo $name --machinereadable 2>$null | Select-String '^Forwarding\(\d+\)="[^,]*,[^,]*,[^,]*,(\d+),')) {
                $used[[int]$r.Matches[0].Groups[1].Value] = $name
            }
        }
    }
    return $used
}

# OS 上で LISTEN 中のポート
function Test-PortListening([int]$port) {
    $l = Get-NetTCPConnection -State Listen -LocalPort $port -ErrorAction SilentlyContinue
    return [bool]$l
}

function Assert-PortsFree {
    $vboxPorts = Get-VBoxUsedHostPorts
    $seen = @{}
    $bad = $false
    foreach ($d in $PortDefs) {
        $p = $d.HostPort
        if ($seen.ContainsKey($p)) {
            Write-Host "  エラー: $($d.Label) と $($seen[$p]) に同じポート $p が指定されています。" -ForegroundColor Red; $bad = $true
        } elseif (Test-PortListening $p) {
            Write-Host "  エラー: $($d.Label) 用ポート $p は他のプログラムが使用中です。" -ForegroundColor Red; $bad = $true
        } elseif ($vboxPorts.ContainsKey($p)) {
            Write-Host "  エラー: $($d.Label) 用ポート $p は VirtualBox の別 VM '$($vboxPorts[$p])' が使用中です。" -ForegroundColor Red; $bad = $true
        }
        $seen[$p] = $d.Label
    }
    if ($bad) {
        $example = ($PortDefs | ForEach-Object { '{0}={1}' -f $_.Name, ($_.HostPort % 10000 + 10000) }) -join ','
        Fail "空いているポートを指定して再実行してください。例: .\vm.ps1 -Action install -Ports `"$example`""
    }
}

function Show-Access {
    $hostName = if ($Public) { $env:COMPUTERNAME } else { 'localhost' }
    Write-Host ""
    Write-Host "================================================================" -ForegroundColor Green
    Write-Host " 接続情報（VM 名: $VmName）" -ForegroundColor Green
    Write-Host "================================================================" -ForegroundColor Green
    foreach ($d in $PortDefs) {
        Write-Host ("  {0,-12}: {1}" -f $d.Label, ($d.Hint -f $hostName, $d.HostPort))
    }
    Write-Host ""
    Write-Host "  停止: stop.bat   /   起動: start.bat   /   削除: remove.bat"
}

function Wait-Ssh {
    $sshPort = (Get-PortDef 'ssh').HostPort
    Write-Step "起動待機中（最大 $BootTimeoutSec 秒）..."
    $deadline = (Get-Date).AddSeconds($BootTimeoutSec)
    while ((Get-Date) -lt $deadline) {
        try {
            $c = New-Object System.Net.Sockets.TcpClient
            $iar = $c.BeginConnect('127.0.0.1', $sshPort, $null, $null)
            if ($iar.AsyncWaitHandle.WaitOne(2000) -and $c.Connected) {
                $c.EndConnect($iar)
                # SSH バナー(SSH-2.0-...)が返れば sshd 起動済み
                $s = $c.GetStream(); $s.ReadTimeout = 3000
                $buf = New-Object byte[] 32
                $n = $s.Read($buf, 0, 32)
                $c.Close()
                if ($n -gt 3 -and [Text.Encoding]::ASCII.GetString($buf, 0, $n).StartsWith('SSH-')) { return $true }
            } else { $c.Close() }
        } catch {}
        Start-Sleep -Seconds 3
    }
    return $false
}

# ACPI シャットダウンを要求し、応答しなければ強制停止する（stop と remove で共用）
function Stop-VmGracefully([int]$timeoutSec = 120) {
    Write-Step "シャットダウン要求を送信（最大 $timeoutSec 秒待機）"
    Invoke-VBox controlvm $VmName acpipowerbutton | Out-Null
    $deadline = (Get-Date).AddSeconds($timeoutSec)
    while ((Get-Date) -lt $deadline -and (Get-VmState) -eq 'running') { Start-Sleep -Seconds 3 }
    if ((Get-VmState) -eq 'running') {
        Write-Warn2 "応答がないため強制停止します"
        Invoke-VBox controlvm $VmName poweroff | Out-Null
    }
}

if ($Ports -and $Action -ne 'install') {
    Write-Warn2 "-Ports は install 時だけ有効です（今回は無視します。変更するには remove → install）"
}

# ---------- Action ----------
switch ($Action) {

'install' {
    Write-Step "VirtualBox: $(& $script:VBox --version)"
    if (Test-VmExists) {
        Fail "VM '$VmName' は既に存在します。起動するには start.bat、作り直すには先に remove.bat を実行してください。"
    }
    if (-not (Test-Path $DiskFile)) { Fail "ディスクイメージが見つかりません: $DiskFile" }
    if ($Ports) { Set-PortOverrides $Ports }

    # ホスト資源チェック（警告のみ）。搭載 16GB の PC でも OS から見える量は 16384MB を少し下回るため、
    # GB 単位に丸めてから 75% と比べる
    $ramGB = [math]::Round((Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory / 1GB)
    if ($MemoryMB -gt ($ramGB * 1024 * 0.75)) {
        Write-Warn2 "VM メモリ ${MemoryMB}MB はホスト搭載メモリ 約${ramGB}GB の 75% を超えています。-MemoryMB で減らすことを推奨します。"
    }
    $cpuMax = (Get-CimInstance Win32_ComputerSystem).NumberOfLogicalProcessors
    if ($Cpus -gt $cpuMax) { Write-Warn2 "CPU 数 $Cpus がホストの論理プロセッサ数 $cpuMax を超えています。" }

    Assert-PortsFree

    $bindIp = '127.0.0.1'
    if ($Public) {
        $bindIp = '0.0.0.0'
        Write-Warn2 "-Public: 同じネットワークの他の PC から、この VM の全ポート（SSH を含む）へ接続できるようになります。"
        Write-Warn2 "初期パスワードのままだと誰でもログインできます。起動後すぐに passwd でパスワードを変更してください。"
    }

    Write-Step "VM を作成: $VmName"
    Invoke-VBox createvm --name $VmName --ostype 'RedHat_64' --register | Out-Null
    try {
        Invoke-VBox modifyvm $VmName --memory $MemoryMB --cpus $Cpus --ioapic on --rtcuseutc on `
            --graphicscontroller vmsvga --vram 16 --audio-driver none --usb-ohci off --usb-ehci off `
            --nic1 nat --nictype1 82540EM --cableconnected1 on | Out-Null

        foreach ($d in $PortDefs) {
            Invoke-VBox modifyvm $VmName --natpf1 "$($d.Name),tcp,$bindIp,$($d.HostPort),,$($d.GuestPort)" | Out-Null
        }

        # ディスク: 元の VDI は触らず、クローン（UUID 再発行）を VM フォルダに作る
        $cfg = (& $script:VBox showvminfo $VmName --machinereadable | Select-String '^CfgFile="(.+)"$').Matches[0].Groups[1].Value -replace '\\\\', '\'
        $vmDir = Split-Path -Parent $cfg
        $dst = Join-Path $vmDir "$VmName.vdi"
        Write-Step "ディスクを取り込み中（数分かかります）: $dst"
        Invoke-VBox clonemedium disk $DiskFile $dst --format VDI | Out-Null

        Invoke-VBox storagectl $VmName --name 'SATA' --add sata --controller IntelAhci --portcount 1 --bootable on | Out-Null
        Invoke-VBox storageattach $VmName --storagectl 'SATA' --port 0 --device 0 --type hdd --medium $dst --nonrotational on | Out-Null
        Invoke-VBox modifyvm $VmName --boot1 disk --boot2 none --boot3 none --boot4 none | Out-Null
    } catch {
        Write-Host $_ -ForegroundColor Red
        Write-Step "作成途中の VM を削除します"
        & $script:VBox unregistervm $VmName --delete 2>$null | Out-Null
        exit 1
    }
    Write-Ok "VM 作成完了（メモリ ${MemoryMB}MB / CPU $Cpus）"

    Write-Step "VM を起動"
    $type = if ($Gui) { 'gui' } else { 'headless' }
    Invoke-VBox startvm $VmName --type $type | Out-Null
    if (Wait-Ssh) { Write-Ok "VM が起動しました" }
    else { Write-Warn2 "起動確認がタイムアウトしました。VirtualBox マネージャーで VM '$VmName' の画面を確認してください。" }
    Show-Access
}

'start' {
    if (-not (Test-VmExists)) { Fail "VM '$VmName' がありません。先に install.bat を実行してください。" }
    Sync-PortsFromVm
    $st = Get-VmState
    if ($st -eq 'running') { Write-Ok "既に起動しています"; Show-Access; break }
    $type = if ($Gui) { 'gui' } else { 'headless' }
    Write-Step "VM を起動"
    Invoke-VBox startvm $VmName --type $type | Out-Null
    if (Wait-Ssh) { Write-Ok "VM が起動しました" } else { Write-Warn2 "起動確認がタイムアウトしました。" }
    Show-Access
}

'stop' {
    if (-not (Test-VmExists)) { Fail "VM '$VmName' がありません。" }
    if ((Get-VmState) -ne 'running') { Write-Ok "既に停止しています"; break }
    Stop-VmGracefully
    Write-Ok "停止しました"
}

'status' {
    if (-not (Test-VmExists)) { Write-Host "VM '$VmName' は存在しません。"; break }
    Sync-PortsFromVm
    Write-Host "VM 名 : $VmName"
    Write-Host "状態  : $(Get-VmState)"
    foreach ($d in $PortDefs) {
        Write-Host ("{0,-6}: {1}" -f $d.Label, ($d.Hint -f 'localhost', $d.HostPort))
    }
    & $script:VBox showvminfo $VmName --machinereadable | Select-String '^(memory|cpus|Forwarding)' | ForEach-Object { "  $($_.Line)" }
}

'remove' {
    if (-not (Test-VmExists)) { Write-Ok "VM '$VmName' は存在しません"; break }
    # 確認を先に行う（中止した場合に VM を止めないため）
    $ans = Read-Host "VM '$VmName' とそのディスク（VM 内のデータを含む）を削除します。よろしいですか? (y/N)"
    if ($ans -ne 'y') { Write-Host "中止しました（VM は変更していません）"; break }
    $st = Get-VmState
    if ($st -eq 'running') { Stop-VmGracefully }
    elseif ($st -eq 'paused') { Invoke-VBox controlvm $VmName poweroff | Out-Null }
    Start-Sleep -Seconds 3   # セッションの解放待ち
    Invoke-VBox unregistervm $VmName --delete | Out-Null
    Write-Ok "削除しました（同梱の vm.vdi は残っています）"
}

}
