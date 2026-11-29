#!/usr/bin/env bash
# 让 LuCI 的 Web 终端在 http/https 下都能打开。
#
# LuCI 的 ttyd 页面用 iframe 直接打开 http://<host>:7681：https 下会被浏览器
# 当作混合内容拦截；ttyd 又只绑定 br-lan，换地址访问就是连接被拒。
# 这里把它收进 nginx 的同源路径 /ttyd/，并让 ttyd 只监听回环地址。
#
# 用法: install_ttyd_webui.sh <OpenWrt 构建目录>
set -e

BUILD_DIR="${1:?用法: install_ttyd_webui.sh <OpenWrt 构建目录>}"
CUSTOM_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)

install_webui_files() {
    local base_files="$BUILD_DIR/package/base-files/files"

    mkdir -p "$base_files/etc/nginx/conf.d" "$base_files/etc/uci-defaults"
    install -m 644 "$CUSTOM_DIR/ttyd.locations" "$base_files/etc/nginx/conf.d/ttyd.locations"
    install -m 544 "$CUSTOM_DIR/993_ttyd_webui" "$base_files/etc/uci-defaults/993_ttyd_webui"
}

find_ttyd_init() {
    local candidate

    # init 脚本由 ttyd 包（feeds/packages/utils/ttyd）提供，不是 LuCI app。
    for candidate in \
        "$BUILD_DIR/feeds/packages/utils/ttyd/files/ttyd.init" \
        "$BUILD_DIR/package/feeds/packages/ttyd/files/ttyd.init" \
        "$BUILD_DIR/feeds/packages/utils/ttyd/root/etc/init.d/ttyd" \
        "$BUILD_DIR/package/feeds/packages/ttyd/root/etc/init.d/ttyd"; do
        if [ -f "$candidate" ]; then
            printf '%s\n' "$candidate"
            return 0
        fi
    done

    # packages feed 有时改名（如 packages_ext），退化为按目录名探测。
    for candidate in "$BUILD_DIR"/feeds/*/utils/ttyd/files/ttyd.init \
        "$BUILD_DIR"/package/feeds/*/ttyd/files/ttyd.init; do
        if [ -f "$candidate" ]; then
            printf '%s\n' "$candidate"
            return 0
        fi
    done
    return 1
}

patch_ttyd_init() {
    local init_path="$1"
    local tmp_dir ins1 ins2

    if grep -q "base_path" "$init_path"; then
        echo "ttyd init 已支持 base_path，跳过"
        return 0
    fi
    if ! grep -q "index:string" "$init_path" || ! grep -q 'index:+-I' "$init_path"; then
        echo "错误：ttyd 包的 init 脚本结构不匹配，无法注入 base_path：$init_path" >&2
        return 1
    fi

    tmp_dir=$(mktemp -d)
    ins1="$tmp_dir/ins1"
    ins2="$tmp_dir/ins2"

    cat >"$ins1" <<'EOF'
		'base_path:string' \
EOF
    cat >"$ins2" <<'EOF'
		${base_path:+-b $base_path} \
EOF

    sed "/index:string/ r $ins1" "$init_path" > "$tmp_dir/ttyd"
    sed "/index:+-I/ r $ins2" "$tmp_dir/ttyd" > "$tmp_dir/ttyd.patched"
    if ! sh -n "$tmp_dir/ttyd.patched"; then
        echo "错误：注入 base_path 后的 ttyd init 脚本语法错误" >&2
        rm -rf "$tmp_dir"
        return 1
    fi
    if ! grep -q "base_path:string" "$tmp_dir/ttyd.patched" ||
        ! grep -q "base_path:+-b" "$tmp_dir/ttyd.patched"; then
        echo "错误：ttyd init 脚本注入 base_path 失败" >&2
        rm -rf "$tmp_dir"
        return 1
    fi

    cp -f "$tmp_dir/ttyd.patched" "$init_path"
    chmod 755 "$init_path"
    rm -rf "$tmp_dir"
    echo "已为 ttyd 注入 base_path 支持"
}

install_webui_files

if ttyd_init=$(find_ttyd_init); then
    patch_ttyd_init "$ttyd_init"
else
    echo "错误：未找到 ttyd 包的 init 脚本（feeds/packages/utils/ttyd），请确认 feeds 已安装" >&2
    exit 1
fi
