#!/bin/bash
# =============================================================================
# hostdisk.sh — ビルド前に「実際の」ディスク空きを確認する（source して使う）
#
#   check_host_disk <必要GB> [用途]
#
# WSL2 では `df /` の値（例: 1007G）は ext4.vhdx の論理サイズで、実ディスク残量ではない。
# vhdx は書き込んだ分だけ Windows 側（C:）で膨らむため、実際に足りなくなるのは C: の空き。
# → WSL では /mnt/c の空きを見る。それ以外（Linux / CI Runner）では作業ディレクトリの df を見る。
#
# 必要量が足りない、または空きを取得できなければ中止する（FORCE=1 で警告のみにして続行）。
# 目安（基盤のみ）: build 10GB / dist 6GB。アプリ部分を有効にしたら入力ファイル・VM・VDI・zip の分を足す。
# =============================================================================
check_host_disk() {
    local need_gb="$1" purpose="${2:-ビルド}" avail_gb where note
    if grep -qi microsoft /proc/version 2>/dev/null && [[ -d /mnt/c ]]; then
        avail_gb=$(df -BG --output=avail /mnt/c | tail -1 | tr -dc '0-9')
        where="Windows C:（WSL の実ディスク）"
        note="※ df / の表示（例 $(df -h --output=size / | tail -1 | tr -d ' ')）は vhdx の論理サイズで、実際の空きではありません"
    else
        avail_gb=$(df -BG --output=avail . | tail -1 | tr -dc '0-9')
        where="$(pwd) のファイルシステム"
        note=""
    fi
    if [[ -z "$avail_gb" ]]; then
        echo "[disk] ERROR: ${where} の空き容量を取得できませんでした（df の失敗）。"
        if [[ "${FORCE:-0}" != "1" ]]; then return 1; fi
        echo "[disk] FORCE=1 のため確認せずに続行します"; return 0
    fi
    echo "[disk] ${purpose}: 必要目安 ${need_gb}GB / ${where} 空き ${avail_gb}GB"
    [[ -n "$note" ]] && echo "[disk] $note"
    if (( avail_gb < need_gb )); then
        echo "[disk] ERROR: 空きが不足しています（${avail_gb}GB < ${need_gb}GB）。容量を空けるか、空きのある環境で実行してください。"
        if [[ "${FORCE:-0}" != "1" ]]; then return 1; fi
        echo "[disk] FORCE=1 のため続行します"
    fi
    return 0
}
