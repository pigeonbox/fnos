#!/usr/bin/env bash
# check-quote-shell-metachars.sh（fnos#255）—— .env 写入转义自证：
# 用仓内 fnos/cmd/install_callback 逐字相同的 quote() 把含反引号的口令写入
# 临时 .env 并用 sh source，断言：
#   1) 取回值与原值逐字相同（无命令替换/展开/截断）；
#   2) 反引号内的命令绝未执行（哨兵文件不得出现）；
#   3) 负对照：去掉反引号转义的旧 quote() 必须判红（判据有牙齿）。
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
CB="$SCRIPT_DIR/../fnos/cmd/install_callback"

# quote_defs_of 把仓内 install_callback 的 quote() 函数体抽出来写入 stdout。
quote_defs_of() {
    awk '/^quote\(\) \{/{f=1} f{print} f && /^\}/{exit}' "$CB"
}

# run_case 用给定 quote() 定义把口令写入临时 .env，经独立 sh source 后回显取回值。
run_case() { # $1 = quote 函数定义文件；$2 = 测试口令；$3 = 哨兵目录
    local defs="$1" pw="$2" guard="$3"
    local tmp
    tmp="$(mktemp -d)"
    {
        cat "$defs"
    } > "$tmp/defs.sh"
    PW_VALUE="$pw" GUARD_DIR="$guard" sh -c '
        pw="$PW_VALUE"
        # shellcheck disable=SC1090
        . "$1/defs.sh"
        printf "PB_ADMIN_PASSWORD=%s\n" "$(quote "$pw")" > "$1/.env"
        # shellcheck disable=SC1091
        . "$1/.env"
        printf "%s" "$PB_ADMIN_PASSWORD"
    ' run_case "$tmp" > "$tmp/out" 2>"$tmp/err" || true
    local got
    got="$(cat "$tmp/out")"
    rm -rf "$tmp"
    printf '%s' "$got"
}

main() {
    local guard
    guard="$(mktemp -d)"
    local pw="CorrectHorse\`touch $guard/PWNED\`Battery"
    pw='CorrectHorse`touch '"$guard"'/PWNED`Battery'

    # 正向：仓内 quote()（含 fnos#255 反引号转义）
    local defs
    defs="$(mktemp)"
    quote_defs_of > "$defs"
    grep -q '`' "$defs" \
        || { echo "✗ install_callback 的 quote() 缺少反引号转义（fnos#255）" >&2; exit 1; }

    local got
    got="$(run_case "$defs" "$pw" "$guard")"
    [ "$got" = "$pw" ] \
        || { echo "✗ quote() 写入 .env 后 source 取回值不一致：got=[$got]" >&2; exit 1; }
    [ ! -e "$guard/PWNED" ] \
        || { echo "✗ 反引号内命令在 source .env 时被执行（fnos#255）" >&2; exit 1; }

    # 负对照：去掉反引号转义规则后必须判红（判据有牙齿）。
    # 用 awk 逐行过滤而不是 sed 转义地狱：丢弃含 `s/\`/\\`/g'` 字面量规则的那一行。
    local old_defs
    old_defs="$(mktemp)"
    awk 'BEGIN{skip=0} /-e .s\/`\/..`\/g./ {next} {print}' "$defs" > "$old_defs"
    if grep -q "s/\`/" "$old_defs"; then
        echo "✗ 负对照构造失败：旧 quote 仍含反引号转义" >&2
        exit 1
    fi
    local got_old
    got_old="$(run_case "$old_defs" "$pw" "$guard")"
    if [ "$got_old" = "$pw" ] && [ ! -e "$guard/PWNED" ]; then
        echo "✗ 负对照失败：去掉反引号转义后判据仍判绿（判据没生效）" >&2
        exit 1
    fi

    rm -f "$defs" "$old_defs"
    rm -rf "$guard"
    echo "✓ quote() 全元字符往返一致，无命令执行（负对照已判红）"
}

main "$@"
