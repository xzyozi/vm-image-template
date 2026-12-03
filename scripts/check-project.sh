#!/bin/bash
# =============================================================================
# check-project.sh — project.env と、案件で書き換えるファイルの食い違いを確認する
#
# 同じ値が複数のファイルに書かれていると、食い違っても配布後まで気づけない。
# 配布物を作る前（make-dist.sh から呼ばれる）に、次の組を突き合わせ、食い違えば止める。
#
#   案件名          project.env の PROJECT_NAME
#                     ↔ dist-src/vm.ps1 の $VmName
#                     ↔ packer/cloud-init/meta-data の local-hostname
#   配布 VM の資源   project.env の DIST_VM_MEMORY_MB / DIST_VM_CPUS
#                     ↔ dist-src/vm.ps1 の $MemoryMB / $Cpus
#                     ↔ dist-src/README.txt の「VM に N GB を割り当てます」（メモリのみ）
#   ポート          dist-src/vm.ps1 の $PortDefs（正本）
#                     ↔ dist-src/README.txt のポート表（| 表示名 | PC 側ポート | ... の行）
#   ログインユーザー  project.env の PKR_VAR_login_user（無ければ rocky）
#                     ↔ dist-src/vm.ps1 の ssh の接続表示（Hint の「ユーザー名@{0}」）
#                     ↔ dist-src/README.txt の「ユーザー: 名前 /」と、ポート表の「ssh -p N 名前@localhost」（後者は無ければ確認しない）
#
# 文字列の照合で読み取るため、書式を変えると読み取れなくなる。読み取れない項目も、見落とさないよう
# 「確認できない」として止める。各ファイルの該当行には、書式を保つよう注記がある。
#
# 使い方: bash scripts/check-project.sh
# 環境変数:
#   ALLOW_TEMPLATE_MARKERS=1  README.txt に雛形マーカーが残っている行は、確認せずに
#                             警告にする（雛形自体の動作確認用。make-dist.sh と同じ）
# 終了コード: 0=すべて一致 / 1=食い違い、または確認できない項目がある
# =============================================================================
set -u
cd "$(dirname "$0")/.."
# shellcheck source=project-env.sh
. scripts/project-env.sh || exit 1

VMPS1=dist-src/vm.ps1
README=dist-src/README.txt
META=packer/cloud-init/meta-data
ALLOW="${ALLOW_TEMPLATE_MARKERS:-0}"
n_ok=0; n_ng=0; n_warn=0

p_ok()   { echo "  OK   $*"; n_ok=$((n_ok + 1)); }
p_ng()   { echo "  NG   $*"; n_ng=$((n_ng + 1)); }
p_warn() { echo "  注意 $*"; n_warn=$((n_warn + 1)); }

# vm.ps1 の param ブロックの既定値を読む。見つからなければ空を返す
ps1_string() { sed -n "s/^[[:space:]]*\[string\]\\\$$1[[:space:]]*=[[:space:]]*'\([^']*\)'.*/\1/p" "$VMPS1" | head -n 1; }
ps1_int()    { sed -n "s/^[[:space:]]*\[int\]\\\$$1[[:space:]]*=[[:space:]]*\([0-9][0-9]*\).*/\1/p" "$VMPS1" | head -n 1; }
# $PortDefs の各行から「表示名|PC 側ポート」を読む
port_defs()  { sed -n "s/^[[:space:]]*\[pscustomobject\]@{.*Label[[:space:]]*=[[:space:]]*'\([^']*\)'.*HostPort[[:space:]]*=[[:space:]]*\([0-9][0-9]*\).*/\1|\2/p" "$VMPS1"; }
# README.txt のポート表に「| 表示名 | ポート |」の行があるか
readme_has_port() {
    awk -F'|' -v label="$1" -v port="$2" '
        function trim(s) { gsub(/^[ \t]+|[ \t]+$/, "", s); return s }
        /^[ \t]*\|/ { if (trim($2) == label && trim($3) == port) found = 1 }
        END { exit !found }' "$README"
}

echo "================================================================"
echo " 案件設定の確認  project.env ↔ dist-src/・cloud-init"
echo "================================================================"
echo " PROJECT_NAME=${PROJECT_NAME}  DIST_VM_MEMORY_MB=${DIST_VM_MEMORY_MB:-(未設定)}  DIST_VM_CPUS=${DIST_VM_CPUS:-(未設定)}"

missing=0
for f in "$VMPS1" "$README" "$META"; do
    if [[ ! -f "$f" ]]; then p_ng "$f がありません"; missing=1; fi
done
if [[ $missing == 1 ]]; then
    echo "結果: 確認できないファイルがあります"
    exit 1
fi

echo ""
echo "[案件名]"
v=$(ps1_string VmName)
if [[ -z "$v" ]]; then
    p_ng "$VMPS1 の \$VmName を読み取れません（[string]\$VmName = '名前', の形で書く）"
elif [[ "$v" == "$PROJECT_NAME" ]]; then
    p_ok "vm.ps1 の \$VmName = $v"
else
    p_ng "project.env の PROJECT_NAME は $PROJECT_NAME、vm.ps1 の \$VmName は $v です"
fi
v=$(sed -n 's/^local-hostname:[[:space:]]*\([^[:space:]#]*\).*/\1/p' "$META" | head -n 1)
if [[ -z "$v" ]]; then
    p_ng "$META の local-hostname を読み取れません（local-hostname: 名前 の形で書く）"
elif [[ "$v" == "$PROJECT_NAME" ]]; then
    p_ok "cloud-init/meta-data の local-hostname = $v"
else
    p_ng "project.env の PROJECT_NAME は $PROJECT_NAME、cloud-init/meta-data の local-hostname は $v です"
fi

echo ""
echo "[配布 VM の資源]"
if [[ ! "${DIST_VM_MEMORY_MB:-}" =~ ^[0-9]+$ ]]; then
    p_ng "project.env の DIST_VM_MEMORY_MB が数値ではありません: ${DIST_VM_MEMORY_MB:-(未設定)}"
else
    v=$(ps1_int MemoryMB)
    if [[ -z "$v" ]]; then
        p_ng "$VMPS1 の \$MemoryMB を読み取れません（[int]\$MemoryMB = 数値, の形で書く）"
    elif [[ "$v" == "$DIST_VM_MEMORY_MB" ]]; then
        p_ok "vm.ps1 の \$MemoryMB = $v"
    else
        p_ng "project.env の DIST_VM_MEMORY_MB は $DIST_VM_MEMORY_MB、vm.ps1 の \$MemoryMB は $v です"
    fi

    # README.txt の「VM に N GB を割り当てます」（N は小数でもよい）。N × 1024 が MB と等しいこと
    line=$(grep -m 1 'GB を割り当てます' "$README" || true)
    if [[ -z "$line" ]]; then
        p_ng "$README に「VM に N GB を割り当てます」の文が見つかりません"
    # パターンを [:] と書くのは、この行自体が雛形マーカーの一覧（grep）に出ないようにするため（make-dist.sh と同じ）
    elif [[ "$line" == *TEMPLATE[:]* ]]; then
        if [[ "$ALLOW" == "1" ]]; then p_warn "README.txt のメモリの記載に雛形マーカーが残っています（ALLOW_TEMPLATE_MARKERS=1 のため確認しない）"
        else p_ng "README.txt のメモリの記載に雛形マーカーが残っていて、確認できません"; fi
    else
        gb=$(printf '%s\n' "$line" | sed -n 's/.*VM に[[:space:]]*\([0-9][0-9]*\(\.[0-9][0-9]*\)\{0,1\}\)[[:space:]]*GB を割り当てます.*/\1/p')
        if [[ -z "$gb" ]]; then
            p_ng "README.txt のメモリの記載を読み取れません（「VM に 4 GB を割り当てます」の形で書く）: $line"
        elif awk -v g="$gb" -v m="$DIST_VM_MEMORY_MB" 'BEGIN { exit !(g * 1024 == m) }'; then
            p_ok "README.txt の「VM に $gb GB を割り当てます」"
        else
            p_ng "project.env の DIST_VM_MEMORY_MB は $DIST_VM_MEMORY_MB（$(awk -v m="$DIST_VM_MEMORY_MB" 'BEGIN { printf "%g", m / 1024 }') GB）、README.txt は $gb GB です"
        fi
    fi
fi
if [[ ! "${DIST_VM_CPUS:-}" =~ ^[0-9]+$ ]]; then
    p_ng "project.env の DIST_VM_CPUS が数値ではありません: ${DIST_VM_CPUS:-(未設定)}"
else
    v=$(ps1_int Cpus)
    if [[ -z "$v" ]]; then
        p_ng "$VMPS1 の \$Cpus を読み取れません（[int]\$Cpus = 数値, の形で書く）"
    elif [[ "$v" == "$DIST_VM_CPUS" ]]; then
        p_ok "vm.ps1 の \$Cpus = $v"
    else
        p_ng "project.env の DIST_VM_CPUS は $DIST_VM_CPUS、vm.ps1 の \$Cpus は $v です"
    fi
fi

echo ""
echo "[ポート]（vm.ps1 の \$PortDefs が正本。README.txt のポート表と照合する）"
defs=$(port_defs)
if [[ -z "$defs" ]]; then
    p_ng "$VMPS1 の \$PortDefs を読み取れません（[pscustomobject]@{ ... Label = '表示名'; HostPort = 数値 ... } の行）"
else
    while IFS='|' read -r label port; do
        if readme_has_port "$label" "$port"; then
            p_ok "README.txt のポート表に「| $label | $port |」がある"
        else
            p_ng "vm.ps1 の \$PortDefs にある $label（PC 側 $port）が、README.txt のポート表に見つかりません（「| $label | $port | ... |」の行を書く）"
        fi
    done <<< "$defs"
fi

echo ""
user="${PKR_VAR_login_user:-rocky}"
echo "[ログインユーザー]（project.env の PKR_VAR_login_user。無ければ rocky）= $user"
# vm.ps1 の ssh の行の Hint にある「ユーザー名@{0}」
ssh_line=$(grep -m 1 "Name = 'ssh'" "$VMPS1" || true)
v=$(printf '%s\n' "$ssh_line" | sed -n "s/.*Hint[[:space:]]*=[[:space:]]*'[^']*[[:space:]]\([A-Za-z0-9_.-][A-Za-z0-9_.-]*\)@{0}.*/\1/p")
if [[ -z "$v" ]]; then
    p_ng "$VMPS1 の ssh の Hint からユーザー名を読み取れません（Hint = 'ssh -p {1} ユーザー名@{0}' の形で書く）"
elif [[ "$v" == "$user" ]]; then
    p_ok "vm.ps1 の ssh の接続表示 = $v@{0}"
else
    p_ng "project.env のログインユーザーは $user、vm.ps1 の ssh の接続表示は $v です"
fi
# README.txt の「ユーザー: 名前 /」
v=$(sed -n 's/.*ユーザー:[[:space:]]*\([A-Za-z0-9_.-][A-Za-z0-9_.-]*\)[[:space:]]*\/.*/\1/p' "$README" | head -n 1)
if [[ -z "$v" ]]; then
    p_ng "$README の「ユーザー: 名前 / 初期パスワード: …」を読み取れません"
elif [[ "$v" == "$user" ]]; then
    p_ok "README.txt の「ユーザー: $v」"
else
    p_ng "project.env のログインユーザーは $user、README.txt の「ユーザー:」は $v です"
fi
# README.txt のポート表の「ssh -p N 名前@localhost」（書いてあれば確認する）
v=$(sed -n 's/.*ssh -p [0-9][0-9]*[[:space:]][[:space:]]*\([A-Za-z0-9_.-][A-Za-z0-9_.-]*\)@localhost.*/\1/p' "$README" | head -n 1)
if [[ -n "$v" ]]; then
    if [[ "$v" == "$user" ]]; then p_ok "README.txt のポート表の「ssh -p N $v@localhost」"
    else p_ng "project.env のログインユーザーは $user、README.txt のポート表の ssh 接続例は $v@localhost です"; fi
fi

echo ""
echo "結果: 一致 ${n_ok} 件 / 食い違い・確認できない項目 ${n_ng} 件 / 注意 ${n_warn} 件"
[[ $n_ng -eq 0 ]]
