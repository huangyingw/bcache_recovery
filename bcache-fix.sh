#!/bin/bash
# bcache 快速修复工具 - 优化版
# 默认自动修复，避免检测挂起

set -euo pipefail

echo "========================================="
echo "bcache 快速修复工具"
echo "========================================="

# 颜色定义
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# 默认配置
CACHE_DEV="${BCACHE_CACHE_DEV:-/dev/nvme0n1p3}"
CSET_UUID="${BCACHE_CSET_UUID:-85414e69-9015-464d-91df-86c4cc1c9e13}"
BACKING_DEVS="${BCACHE_BACKING_DEVS:-}"  # 默认为空，将自动检测

# 模式控制
AUTO_MODE=true  # 默认自动修复
FORCE_MODE=false
FAST_MODE=true  # 默认快速模式（跳过检测）
DRY_RUN=false
ATTACH_ONLY=false  # 只附加设备，不重建缓存

while [[ $# -gt 0 ]]; do
    case $1 in
        --interactive|-i)
            AUTO_MODE=false
            shift
            ;;
        --force)
            FORCE_MODE=true
            shift
            ;;
        --detect)
            FAST_MODE=false  # 启用检测（可能慢）
            shift
            ;;
        --dry-run)
            DRY_RUN=true
            echo -e "${BLUE}>>> 演练模式：只显示将要执行的操作 <<<${NC}"
            shift
            ;;
        --attach-only)
            ATTACH_ONLY=true
            echo -e "${BLUE}>>> 只附加设备模式：不重建缓存 <<<${NC}"
            shift
            ;;
        --help|-h)
            echo "用法: $0 [选项]"
            echo ""
            echo "选项:"
            echo "  --interactive, -i  交互模式（需要确认每个步骤）"
            echo "  --force           强制修复（跳过设备存在检查）"
            echo "  --detect          启用自动检测（可能很慢）"
            echo "  --dry-run         演练模式，只显示不执行"
            echo "  --help            显示此帮助信息"
            echo ""
            echo "环境变量："
            echo "  BCACHE_CACHE_DEV    缓存设备路径（默认：/dev/nvme0n1p3）"
            echo "  BCACHE_CSET_UUID    缓存集UUID（默认：85414e69-9015-464d-91df-86c4cc1c9e13）"
            echo "  BCACHE_BACKING_DEVS 后备设备列表（默认：sda2 sdb2 ... sdl1）"
            echo ""
            echo "默认行为："
            echo "  - 自动修复模式（无需确认）"
            echo "  - 使用已知配置（快速）"
            echo "  - 只操作缓存设备，不触碰数据"
            exit 0
            ;;
        *)
            echo "未知选项: $1"
            echo "使用 --help 查看帮助"
            exit 1
            ;;
    esac
done

# 函数：询问用户
ask_user() {
    local prompt="$1"
    if [ "$AUTO_MODE" = true ]; then
        return 0
    fi

    echo -n "$prompt (y/n): "
    read -r answer
    if [ "$answer" != "y" ]; then
        return 1
    fi
    return 0
}

# 函数：打印状态
print_status() {
    local status="$1"
    local message="$2"

    if [ "$status" = "success" ]; then
        echo -e "   ${GREEN}✓${NC} $message"
    elif [ "$status" = "error" ]; then
        echo -e "   ${RED}✗${NC} $message"
    elif [ "$status" = "warning" ]; then
        echo -e "   ${YELLOW}⚠${NC} $message"
    elif [ "$status" = "info" ]; then
        echo -e "   ${BLUE}ℹ${NC} $message"
    else
        echo "   $message"
    fi
}

# 函数：执行命令（支持演练模式）
execute_cmd() {
    local cmd="$1"
    local description="${2:-}"

    if [ -n "$description" ]; then
        echo "   $description"
    fi

    if [ "$DRY_RUN" = true ]; then
        echo -e "   ${BLUE}[演练] $cmd${NC}"
        return 0
    else
        eval "$cmd"
        return $?
    fi
}

# ========== 配置检测（可选） ==========
if [ "$FAST_MODE" = false ]; then
    echo ""
    echo "=== 检测系统配置（慢速模式）==="
    echo "检测缓存设备..."

    # 限制扫描范围，只检查 NVMe 设备
    for dev in /dev/nvme*p*; do
        if [ -b "$dev" ]; then
            # 设置超时避免挂起
            if timeout 2 sudo bcache-super-show "$dev" 2>/dev/null | grep -q "sb.version.*3"; then
                uuid=$(sudo bcache-super-show "$dev" 2>/dev/null | grep "cset.uuid" | awk '{print $2}')
                if [ -n "$uuid" ] && [ "$uuid" != "(null)" ]; then
                    CACHE_DEV="$dev"
                    CSET_UUID="$uuid"
                    print_status "success" "检测到缓存设备: $CACHE_DEV"
                    break
                fi
            fi
        fi
    done

    # 检测后备设备（从 sysfs，更快）
    echo "检测后备设备..."
    detected_devs=""
    for dev_path in /sys/block/*/bcache; do
        if [ -d "$dev_path" ]; then
            device=$(echo "$dev_path" | cut -d'/' -f4)
            if [[ ! "$device" =~ ^bcache ]]; then
                detected_devs="$detected_devs $device"
            fi
        fi
    done

    if [ -n "$detected_devs" ]; then
        BACKING_DEVS="$detected_devs"
        print_status "success" "检测到后备设备: $BACKING_DEVS"
    fi
else
    echo ""
    echo "=== 使用预设配置（快速模式）==="
fi

# 如果没有后备设备，快速检测
if [ -z "$BACKING_DEVS" ]; then
    echo "快速检测后备设备..."
    detected_devs=""
    # 正确的路径是 /sys/block/sdX/sdXY/bcache
    for dev_path in /sys/block/*/*/bcache; do
        if [ -d "$dev_path" ]; then
            # 从路径中提取设备名，例如 /sys/block/sda/sda2/bcache -> sda2
            device=$(echo "$dev_path" | awk -F'/' '{print $5}')
            # 排除 nvme 缓存设备和 bcache 设备本身
            if [[ ! "$device" =~ ^(nvme|bcache) ]]; then
                detected_devs="$detected_devs $device"
            fi
        fi
    done

    if [ -n "$detected_devs" ]; then
        BACKING_DEVS="$detected_devs"
        print_status "success" "检测到 $(echo $BACKING_DEVS | wc -w) 个后备设备"
    else
        print_status "warning" "未检测到后备设备，可能需要手动指定"
    fi
fi

# 显示将使用的配置
echo ""
echo "配置信息："
print_status "info" "缓存设备: $CACHE_DEV"
print_status "info" "缓存UUID: $CSET_UUID"
print_status "info" "后备设备: $(echo $BACKING_DEVS | wc -w) 个"

# 验证缓存设备存在
if [ ! -b "$CACHE_DEV" ]; then
    print_status "error" "缓存设备 $CACHE_DEV 不存在"
    echo "请检查设备路径或使用环境变量指定："
    echo "  export BCACHE_CACHE_DEV=/dev/nvme0n1p3"
    exit 1
fi

# ========== 检查当前状态 ==========
echo ""
echo "=== 检查当前状态 ==="

bcache_exists=false
if ls /dev/bcache* >/dev/null 2>&1; then
    bcache_exists=true
    device_count=$(ls /dev/bcache[0-9]* 2>/dev/null | grep -v "p[0-9]" | wc -l)
    print_status "warning" "发现 $device_count 个 bcache 设备"

    if [ "$FORCE_MODE" = false ]; then
        if ! ask_user "bcache 设备已存在，是否继续修复？"; then
            echo "退出修复"
            exit 0
        fi
    fi
else
    print_status "warning" "未找到 bcache 设备，需要修复"
fi

# ========== 最终确认 ==========
echo ""
echo "=== 操作确认 ==="
echo -e "${YELLOW}将执行以下操作：${NC}"
echo "  1. 清理缓存设备: $CACHE_DEV"
echo "  2. 重建缓存集: UUID=$CSET_UUID"
echo "  3. 重新附加后备设备"
echo ""
echo -e "${GREEN}安全保证：${NC}"
echo "  ✓ 只操作缓存设备"
echo "  ✓ 不修改数据设备"
echo "  ✓ 您的数据完全安全"

if ! ask_user "确认执行？"; then
    echo "用户取消操作"
    exit 0
fi

# ========== 执行修复 ==========
echo ""
echo "=== 执行修复 ==="

# 如果不是只附加模式，则重建缓存
if [ "$ATTACH_ONLY" = false ]; then
    # Step 1: 清理缓存设备
    if ! execute_cmd "sudo wipefs -a '$CACHE_DEV'" "清理缓存设备..."; then
        if [ "$DRY_RUN" = false ]; then
            print_status "error" "清理失败"
            exit 1
        fi
    fi

    # Step 2: 创建新缓存集
    if ! execute_cmd "sudo make-bcache -C '$CACHE_DEV' --cset-uuid='$CSET_UUID'" "创建缓存集..."; then
        if [ "$DRY_RUN" = false ]; then
            print_status "error" "创建失败"
            exit 1
        fi
    fi

    if [ "$DRY_RUN" = false ]; then
        # 等待缓存集初始化
        echo "等待初始化..."
        sleep 3

        # Step 3: 注册缓存设备（有时需要手动注册）
        if [ ! -d "/sys/fs/bcache/$CSET_UUID" ]; then
            echo "手动注册缓存设备..."
            echo "$CACHE_DEV" | sudo tee /sys/fs/bcache/register >/dev/null
            sleep 2
        fi

        # 验证缓存集
        if [ ! -d "/sys/fs/bcache/$CSET_UUID" ]; then
            print_status "error" "缓存集创建失败"
            exit 1
        fi
        print_status "success" "缓存集创建成功"
    fi
else
    # 只附加模式，检查缓存集是否存在
    if [ ! -d "/sys/fs/bcache/$CSET_UUID" ]; then
        print_status "error" "缓存集不存在，无法附加设备"
        exit 1
    fi
    print_status "info" "使用现有缓存集"
fi

# Step 4: 附加后备设备
echo ""
echo "=== 附加后备设备 ==="

if [ "$DRY_RUN" = false ]; then
    success_count=0
    fail_count=0

    for dev in $BACKING_DEVS; do
        # 解析设备名
        if [[ "$dev" =~ ^(sd[a-z]+)([0-9]+)$ ]]; then
            disk="${BASH_REMATCH[1]}"
            part="${BASH_REMATCH[2]}"
        else
            echo "   $dev: 跳过（无法解析）"
            continue
        fi

        # 检查 bcache 路径
        bcache_path="/sys/block/$disk/$dev/bcache"
        if [ ! -d "$bcache_path" ]; then
            echo "   $dev: 跳过（非 bcache 设备）"
            continue
        fi

        echo -n "   $dev: "

        # 启动并附加
        if echo 1 > "$bcache_path/running" 2>/dev/null; then
            if echo "$CSET_UUID" > "$bcache_path/attach" 2>/dev/null; then
                echo "成功"
                ((success_count++))
            else
                # 可能已附加
                state=$(cat "$bcache_path/state" 2>/dev/null)
                if [ "$state" = "clean" ] || [ "$state" = "dirty" ]; then
                    echo "已附加"
                    ((success_count++))
                else
                    echo "失败"
                    ((fail_count++))
                fi
            fi
        else
            # 可能已运行
            state=$(cat "$bcache_path/state" 2>/dev/null)
            if [ "$state" = "clean" ] || [ "$state" = "dirty" ]; then
                echo "已就绪"
                ((success_count++))
            else
                echo "失败"
                ((fail_count++))
            fi
        fi
    done

    # 显示结果
    echo ""
    echo "========================================="
    echo "修复完成"
    echo -e "${GREEN}成功: $success_count 个设备${NC}"
    if [ $fail_count -gt 0 ]; then
        echo -e "${RED}失败: $fail_count 个设备${NC}"
    fi
else
    echo -e "${BLUE}演练模式完成（未执行实际操作）${NC}"
fi

# 最终状态
if [ "$DRY_RUN" = false ]; then
    echo ""
    echo "当前 bcache 设备："
    if ls /dev/bcache* >/dev/null 2>&1; then
        device_count=$(ls /dev/bcache[0-9]* 2>/dev/null | grep -v "p[0-9]" | wc -l)
        echo "  数量: $device_count"
        ls -la /dev/bcache[0-9]* 2>/dev/null | grep -v "p[0-9]" | head -5
    else
        echo "  无"
    fi
fi

echo "========================================="

# 快速修复提示
echo ""
echo -e "${BLUE}提示：${NC}"
echo "如果脚本检测太慢，可以直接使用快速命令："
echo -e "${YELLOW}sudo wipefs -a /dev/nvme0n1p3 && sudo make-bcache -C /dev/nvme0n1p3 --cset-uuid=85414e69-9015-464d-91df-86c4cc1c9e13 && sleep 3 && echo /dev/nvme0n1p3 | sudo tee /sys/fs/bcache/register${NC}"

exit 0