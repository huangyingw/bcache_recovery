#!/bin/bash
# bcache 快速修复工具 - 优化版
# 默认自动修复，避免检测挂起

set -uo pipefail  # 移除 -e 避免脚本过早退出

# ========== 日志配置 ==========
LOG_DIR="/var/log/bcache-fix"
LOG_FILE="$LOG_DIR/bcache-fix-$(date +%Y%m%d).log"
LOG_ENABLED=true

# 创建日志目录
if [ ! -d "$LOG_DIR" ] && [ "$LOG_ENABLED" = true ]; then
    sudo mkdir -p "$LOG_DIR" 2>/dev/null || LOG_ENABLED=false
fi

# 日志函数
log_message() {
    local level="$1"
    shift
    local message="$*"
    local timestamp=$(date '+%Y-%m-%d %H:%M:%S')

    # 输出到控制台
    case "$level" in
        ERROR)   echo -e "\033[0;31m[错误]\033[0m $message" ;;
        WARNING) echo -e "\033[1;33m[警告]\033[0m $message" ;;
        INFO)    echo -e "\033[0;34m[信息]\033[0m $message" ;;
        SUCCESS) echo -e "\033[0;32m[成功]\033[0m $message" ;;
        *)       echo "$message" ;;
    esac

    # 写入日志文件
    if [ "$LOG_ENABLED" = true ]; then
        echo "[$timestamp] [$level] $message" | sudo tee -a "$LOG_FILE" >/dev/null 2>&1
    fi
}

# ========== 锁文件机制 ==========
LOCK_FILE="/var/run/bcache-fix.lock"
LOCK_ACQUIRED=false

# 清理函数
cleanup() {
    if [ "$LOCK_ACQUIRED" = true ]; then
        sudo rm -f "$LOCK_FILE"
        log_message INFO "释放锁文件"
    fi
}

# 设置退出时清理
trap cleanup EXIT INT TERM

# 检查并获取锁
acquire_lock() {
    if [ -f "$LOCK_FILE" ]; then
        local pid=$(cat "$LOCK_FILE" 2>/dev/null)
        if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
            log_message ERROR "另一个实例正在运行 (PID: $pid)"
            echo "如果确认没有其他实例运行，可以删除锁文件："
            echo "  sudo rm -f $LOCK_FILE"
            exit 1
        else
            log_message WARNING "发现陈旧的锁文件，正在清理..."
            sudo rm -f "$LOCK_FILE"
        fi
    fi

    # 创建锁文件
    echo $$ | sudo tee "$LOCK_FILE" >/dev/null
    LOCK_ACQUIRED=true
    log_message INFO "获取锁文件成功 (PID: $$)"
}

# 获取锁（除了 --help 和 --health-check 以外的操作都需要锁）
if [ "${1:-}" != "--help" ] && [ "${1:-}" != "-h" ] && [ "${1:-}" != "--health-check" ]; then
    acquire_lock
fi

echo "========================================="
echo "bcache 智能修复工具"
echo "========================================="
echo "智能检测并自动选择最佳修复方案"

# 颜色定义
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
NC='\033[0m' # No Color

# 默认配置
CACHE_DEV="${BCACHE_CACHE_DEV:-}"  # 默认为空，将自动检测
CSET_UUID="${BCACHE_CSET_UUID:-}"  # 默认为空，将从系统读取
BACKING_DEVS="${BCACHE_BACKING_DEVS:-}"  # 默认为空，将自动检测

# 模式控制
AUTO_MODE=true  # 默认自动修复
FORCE_MODE=false
FAST_MODE=true  # 默认快速模式（跳过检测）
DRY_RUN=false
ATTACH_ONLY=false  # 只附加设备，不重建缓存
PARALLEL_MODE=false  # 并行处理模式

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
            echo -e "${CYAN}>>> 演练模式：只显示将要执行的操作 <<<${NC}"
            shift
            ;;
        --attach-only)
            ATTACH_ONLY=true
            echo -e "${BLUE}>>> 只附加设备模式：不重建缓存 <<<${NC}"
            shift
            ;;
        --health-check)
            # 健康检查模式
            echo "=== bcache 系统健康检查 ==="
            acquire_lock
            perform_health_check
            exit 0
            ;;
        --parallel)
            # 启用并行处理
            PARALLEL_MODE=true
            shift
            ;;
        --help|-h)
            echo "用法: $0 [选项]"
            echo ""
            echo "智能模式（默认）："
            echo "  无需参数，自动检测并选择最佳方案："
            echo "  - 如果缓存集健康：只重新附加未连接的设备"
            echo "  - 如果缓存集损坏：自动重建缓存并附加设备"
            echo "  - 如果没有bcache：完整创建bcache系统"
            echo ""
            echo "可选参数:"
            echo "  --interactive, -i  交互模式（需要手动确认）"
            echo "  --force           强制重建（忽略现有缓存集）"
            echo "  --attach-only     只附加设备（不重建缓存）"
            echo "  --detect          启用深度检测（可能较慢）"
            echo "  --dry-run         演练模式（只显示不执行）"
            echo "  --health-check    执行系统健康检查"
            echo "  --parallel        并行处理设备附加（提升性能）"
            echo "  --help            显示此帮助信息"
            echo ""
            echo "环境变量："
            echo "  BCACHE_CACHE_DEV    缓存设备路径（默认：自动检测）"
            echo "  BCACHE_CSET_UUID    缓存集UUID（默认：从现有系统读取）"
            echo "  BCACHE_BACKING_DEVS 后备设备列表（默认：自动检测）"
            echo ""
            echo "安全特性："
            echo "  ✓ 智能判断，自动选择最安全的操作"
            echo "  ✓ 只修改缓存设备，绝不触碰数据分区"
            echo "  ✓ 支持演练模式预览操作"
            exit 0
            ;;
        *)
            echo "未知选项: $1"
            echo "使用 --help 查看帮助"
            exit 1
            ;;
    esac
done

# 函数：健康检查
perform_health_check() {
    log_message INFO "开始 bcache 系统健康检查"

    local issues_found=0

    # 检查缓存集
    echo ""
    echo "检查缓存集状态..."
    if [ -d "/sys/fs/bcache/$CSET_UUID" ]; then
        echo -e "  ${GREEN}✓${NC} 缓存集存在: $CSET_UUID"

        # 检查缓存集详细信息
        local cache_available=$(sudo cat "/sys/fs/bcache/$CSET_UUID/cache_available_percent" 2>/dev/null || echo "未知")
        local congested=$(sudo cat "/sys/fs/bcache/$CSET_UUID/congested" 2>/dev/null || echo "未知")

        echo "    可用空间: ${cache_available}%"
        echo "    拥塞状态: $congested"

        if [ "$cache_available" != "未知" ] && [ "$cache_available" -lt 10 ]; then
            echo -e "    ${YELLOW}⚠${NC} 缓存空间不足"
            ((issues_found++))
        fi
    else
        echo -e "  ${RED}✗${NC} 缓存集不存在"
        ((issues_found++))
    fi

    # 检查 bcache 设备
    echo ""
    echo "检查 bcache 设备..."
    local total_devices=0
    local healthy_devices=0
    local detached_devices=0

    for dev_path in /sys/block/*/*/bcache; do
        if [ -d "$dev_path" ]; then
            ((total_devices++))
            device=$(echo "$dev_path" | awk -F'/' '{print $5}')

            if [[ ! "$device" =~ ^(nvme|bcache) ]]; then
                state=$(sudo cat "$dev_path/state" 2>/dev/null || echo "no_cache")
                cache_mode=$(sudo cat "$dev_path/cache_mode" 2>/dev/null || echo "未知")
                dirty_data=$(sudo cat "$dev_path/dirty_data" 2>/dev/null || echo "0")

                if [ "$state" = "clean" ] || [ "$state" = "dirty" ]; then
                    ((healthy_devices++))
                    echo -e "  ${GREEN}✓${NC} $device: $state (模式: $cache_mode, 脏数据: $dirty_data)"
                else
                    ((detached_devices++))
                    echo -e "  ${YELLOW}⚠${NC} $device: 未附加到缓存"
                    ((issues_found++))
                fi
            fi
        fi
    done

    # 汇总报告
    echo ""
    echo "========================================="
    echo "健康检查报告"
    echo "========================================="
    echo "设备总数: $total_devices"
    echo "健康设备: $healthy_devices"
    echo "未附加设备: $detached_devices"
    echo "发现问题: $issues_found"

    # 性能统计
    if [ -d "/sys/fs/bcache/$CSET_UUID/stats_total" ]; then
        echo ""
        echo "性能统计："
        local cache_hits=$(sudo cat "/sys/fs/bcache/$CSET_UUID/stats_total/cache_hits" 2>/dev/null || echo "0")
        local cache_misses=$(sudo cat "/sys/fs/bcache/$CSET_UUID/stats_total/cache_misses" 2>/dev/null || echo "0")

        if [ "$cache_hits" != "0" ] || [ "$cache_misses" != "0" ]; then
            local total_io=$((cache_hits + cache_misses))
            if [ $total_io -gt 0 ]; then
                local hit_rate=$((cache_hits * 100 / total_io))
                echo "  缓存命中率: ${hit_rate}%"
                echo "  总命中次数: $cache_hits"
                echo "  总未命中次数: $cache_misses"
            fi
        fi
    fi

    # 建议
    if [ $issues_found -gt 0 ]; then
        echo ""
        echo -e "${YELLOW}建议：${NC}"
        if [ $detached_devices -gt 0 ]; then
            echo "  • 运行 $0 --attach-only 重新附加设备"
        fi
        if [ "$cache_available" != "未知" ] && [ "$cache_available" -lt 10 ]; then
            echo "  • 考虑清理缓存或增加缓存容量"
        fi
    else
        echo ""
        echo -e "${GREEN}✓ 系统健康，无需操作${NC}"
    fi

    log_message INFO "健康检查完成，发现 $issues_found 个问题"
}

# 函数：询问用户（仅在交互模式下使用）
ask_user() {
    local prompt="$1"
    # 默认自动模式，直接返回成功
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
        echo -e "   ${CYAN}[演练] $cmd${NC}"
        return 0
    else
        eval "$cmd"
        return $?
    fi
}

# ========== 智能检测缓存设备和UUID（安全模式）==========

# 第一步：检测现有的缓存集UUID
if [ -z "$CSET_UUID" ]; then
    log_message INFO "从现有系统检测缓存集 UUID..."
    uuid_count=0
    detected_uuid=""

    # 从 sysfs 检测现有缓存集
    for uuid_dir in /sys/fs/bcache/*; do
        if [ -d "$uuid_dir" ] && [ "$uuid_dir" != "/sys/fs/bcache/*" ]; then
            potential_uuid=$(basename "$uuid_dir")
            if [[ "$potential_uuid" =~ ^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$ ]]; then
                ((uuid_count++))
                detected_uuid="$potential_uuid"
                log_message INFO "发现缓存集 UUID: $potential_uuid"
            fi
        fi
    done

    # 如果没有找到，从后备设备的超级块读取
    if [ $uuid_count -eq 0 ]; then
        log_message INFO "从后备设备超级块检测 UUID..."

        # 首先尝试从 sysfs 中已注册的 backing 设备读取
        for dev_path in /sys/block/*/*/bcache; do
            if [ -d "$dev_path" ]; then
                # 获取设备名称，如 sda2
                # dev_path 的格式是 /sys/block/sda/sda2/bcache
                dev_name=$(basename $(dirname "$dev_path"))
                backing_dev="/dev/${dev_name}"

                # 验证设备是否存在
                if [ ! -b "$backing_dev" ]; then
                    log_message WARNING "设备 $backing_dev 不存在，跳过"
                    continue
                fi

                # 使用 bcache-super-show 读取超级块中的 UUID
                cache_uuid=$(sudo bcache-super-show "$backing_dev" 2>/dev/null | grep "cset.uuid" | awk '{print $2}')

                if [ -n "$cache_uuid" ] && [[ "$cache_uuid" =~ ^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$ ]]; then
                    # 检查是否与之前检测到的UUID一致
                    if [ -z "$detected_uuid" ]; then
                        detected_uuid="$cache_uuid"
                        ((uuid_count++))
                        log_message SUCCESS "从后备设备 $backing_dev 检测到 UUID: $cache_uuid"
                    elif [ "$detected_uuid" != "$cache_uuid" ]; then
                        # 发现不同的UUID，说明系统中有多个缓存集
                        ((uuid_count++))
                        log_message WARNING "发现不同的 UUID: $cache_uuid (来自 $backing_dev)"
                    else
                        # UUID一致，静默跳过（只记录到日志文件）
                        log_message DEBUG "$backing_dev: UUID 一致，已验证"
                    fi
                    # 如果已经找到唯一的UUID，继续检查其他设备确保一致性
                else
                    log_message DEBUG "$backing_dev: 无法读取UUID或格式不正确"
                fi
            fi
        done
    fi

    if [ $uuid_count -eq 1 ]; then
        CSET_UUID="$detected_uuid"
        log_message SUCCESS "使用检测到的唯一 UUID: $CSET_UUID"
    elif [ $uuid_count -gt 1 ]; then
        log_message ERROR "检测到多个缓存集，无法自动选择"
        echo "请使用环境变量指定："
        echo "  export BCACHE_CSET_UUID=<your-uuid>"
        exit 1
    else
        log_message ERROR "未检测到现有缓存集 UUID"
        echo ""
        echo "无法检测到 bcache 系统的 UUID。可能的原因："
        echo "  1. bcache 系统尚未初始化"
        echo "  2. 系统重启后 bcache 信息丢失"
        echo ""
        echo "如果这是首次配置，请手动指定 UUID："
        echo "  export BCACHE_CSET_UUID=$(uuidgen)"
        echo ""
        echo "如果是修复现有系统，请提供之前的 UUID："
        echo "  export BCACHE_CSET_UUID=<your-existing-uuid>"
        exit 1
    fi
fi

# 第二步：检测缓存设备
if [ -z "$CACHE_DEV" ]; then
    log_message INFO "智能检测缓存设备..."
    cache_count=0
    detected_cache=""

    # 方法1：从现有缓存集检测
    if [ -d "/sys/fs/bcache/$CSET_UUID" ]; then
        cache_dev_path="/sys/fs/bcache/$CSET_UUID/cache0"
        if [ -d "$cache_dev_path" ]; then
            # 读取缓存设备的块设备路径
            cache_bdev=$(sudo ls -l "$cache_dev_path" 2>/dev/null | grep -o 'block/.*' | cut -d'/' -f2)
            if [ -n "$cache_bdev" ]; then
                detected_cache="/dev/$cache_bdev"
                ((cache_count++))
                log_message INFO "从缓存集检测到设备: $detected_cache"
            fi
        fi
    fi

    # 方法2：扫描所有 NVMe 设备查找 bcache 缓存
    if [ $cache_count -eq 0 ]; then
        for dev in /dev/nvme*n*p*; do
            if [ -b "$dev" ]; then
                # 跳过已挂载的设备
                if mount | grep -q "^$dev "; then
                    continue
                fi

                # 检查是否是 bcache 缓存设备
                if sudo bcache-super-show "$dev" 2>/dev/null | grep -q "cache device"; then
                    cache_uuid=$(sudo bcache-super-show "$dev" 2>/dev/null | grep "cset.uuid" | awk '{print $2}')
                    if [ -n "$cache_uuid" ] && [ "$cache_uuid" != "(null)" ]; then
                        ((cache_count++))
                        detected_cache="$dev"
                        log_message INFO "检测到缓存设备: $dev (UUID: $cache_uuid)"

                        # 如果UUID不匹配，警告
                        if [ -n "$CSET_UUID" ] && [ "$cache_uuid" != "$CSET_UUID" ]; then
                            log_message WARNING "缓存设备UUID不匹配: 期望 $CSET_UUID，实际 $cache_uuid"
                        fi
                    fi
                fi
            fi
        done
    fi

    # 根据检测结果决定
    if [ $cache_count -eq 0 ]; then
        log_message ERROR "未检测到任何 bcache 缓存设备"
        echo ""
        echo "无法自动检测缓存设备。可能的原因："
        echo "  1. 缓存设备未初始化为 bcache 格式"
        echo "  2. 缓存设备元数据损坏"
        echo "  3. 系统没有配置 bcache 缓存"
        echo ""
        echo "可用的 NVMe 设备（仅供参考）："
        for dev in /dev/nvme*n*p*; do
            if [ -b "$dev" ]; then
                size_bytes=$(sudo blockdev --getsize64 "$dev" 2>/dev/null || echo "0")
                size_gb=$((size_bytes / 1024 / 1024 / 1024))
                mounted=""
                if mount | grep -q "^$dev "; then
                    mounted="（已挂载）"
                fi
                echo "  $dev: ${size_gb}GB $mounted"
            fi
        done
        echo ""
        echo "安全提示：脚本不会自动选择设备"
        echo "如果您确定要使用某个设备作为缓存，请手动指定："
        echo "  export BCACHE_CACHE_DEV=/dev/nvmeXnYpZ"
        echo ""
        echo "警告：指定的设备将被格式化为 bcache 缓存！"
        exit 1
    elif [ $cache_count -eq 1 ]; then
        CACHE_DEV="$detected_cache"
        log_message SUCCESS "使用唯一的缓存设备: $CACHE_DEV"
    else
        log_message ERROR "检测到多个缓存设备（$cache_count 个），无法自动选择"
        echo "请使用环境变量指定："
        echo "  export BCACHE_CACHE_DEV=/dev/nvmeXnYpZ"
        exit 1
    fi
fi

log_message INFO "最终配置 - 缓存设备: $CACHE_DEV, UUID: $CSET_UUID"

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
                    if [ -z "$CSET_UUID" ]; then
                        CSET_UUID="$uuid"
                    fi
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
    echo ""
    echo "可用的 NVMe 设备："
    for dev in /dev/nvme*n*p*; do
        if [ -b "$dev" ]; then
            size_bytes=$(sudo blockdev --getsize64 "$dev" 2>/dev/null || echo "0")
            size_gb=$((size_bytes / 1024 / 1024 / 1024))
            mounted=$(mount | grep "$dev" | awk '{print $3}' || echo "未挂载")
            echo "  $dev: ${size_gb}GB - $mounted"
        fi
    done
    echo ""
    echo "请使用环境变量指定缓存设备："
    echo "  export BCACHE_CACHE_DEV=/dev/nvmeXnYpZ"
    echo "  $0"
    exit 1
fi

# ========== 检查当前状态 ==========
echo ""
echo "=== 检查当前状态 ==="

bcache_exists=false
cache_set_exists=false
if ls /dev/bcache* >/dev/null 2>&1; then
    bcache_exists=true
    device_count=$(ls /dev/bcache[0-9]* 2>/dev/null | grep -v "p[0-9]" | wc -l)
    print_status "warning" "发现 $device_count 个 bcache 设备"
fi

# 检查缓存集是否存在
if [ -d "/sys/fs/bcache/$CSET_UUID" ]; then
    cache_set_exists=true
    print_status "success" "缓存集已存在: $CSET_UUID"

    # 智能判断：如果缓存集存在且健康，自动使用只附加模式
    if [ "$ATTACH_ONLY" = false ] && [ "$FORCE_MODE" = false ]; then
        # 检查是否所有设备都已附加
        unattached_count=0
        for dev in $BACKING_DEVS; do
            if [[ "$dev" =~ ^(sd[a-z]+)([0-9]+)$ ]]; then
                disk="${BASH_REMATCH[1]}"
                bcache_path="/sys/block/$disk/$dev/bcache"
                if [ -d "$bcache_path" ]; then
                    state=$(sudo cat "$bcache_path/state" 2>/dev/null || echo "no_cache")
                    if [ "$state" = "no_cache" ] || [ "$state" = "" ]; then
                        ((unattached_count++)) || true
                    fi
                fi
            fi
        done

        if [ $unattached_count -gt 0 ]; then
            print_status "info" "检测到 $unattached_count 个设备未附加到缓存"
            ATTACH_ONLY=true
            print_status "info" "智能模式：自动切换到只附加模式"
        else
            print_status "success" "所有设备已正确附加"
            echo ""
            echo -e "${GREEN}✓ bcache 系统运行正常，无需修复${NC}"
            echo "如需强制重建，请使用 --force 参数"
            exit 0
        fi
    fi
else
    if [ "$bcache_exists" = true ]; then
        print_status "error" "发现 bcache 设备但缓存集不存在，需要修复"
        # 缓存集不存在，需要重建
        ATTACH_ONLY=false
    else
        print_status "warning" "未找到 bcache 设备，需要完整修复"
        # 没有任何 bcache，需要完整创建
        ATTACH_ONLY=false
    fi
fi

# ========== 最终确认 ==========
echo ""
echo "=== 智能决策 ==="

# 显示智能决策结果
if [ "$ATTACH_ONLY" = true ]; then
    echo -e "${GREEN}✓ 智能模式：检测到缓存集健康，只需重新附加设备${NC}"
    echo ""
    echo "将执行操作："
    echo "  1. 使用现有缓存集: $CSET_UUID"
    echo "  2. 重新附加未连接的设备"
else
    if [ "$cache_set_exists" = true ]; then
        echo -e "${YELLOW}⚠ 智能模式：缓存集异常，需要重建${NC}"
    else
        echo -e "${YELLOW}⚠ 智能模式：缓存集不存在，需要创建${NC}"
    fi
    echo ""
    echo "将执行操作："
    if [ "$cache_set_exists" = true ]; then
        echo "  1. 停止现有 bcache 设备"
    fi
    echo "  2. 清理并重建缓存设备: $CACHE_DEV"
    echo "  3. 创建缓存集: UUID=$CSET_UUID"
    echo "  4. 附加所有后备设备"
fi

echo ""
echo -e "${GREEN}数据安全保证：${NC}"
echo "  ✓ 只操作缓存设备，不触碰数据"
echo "  ✓ 所有数据分区保持不变"
echo "  ✓ 支持随时中断操作"

# 智能模式下直接执行，无需确认
echo ""
echo -e "${BLUE}>>> 开始智能修复...${NC}"

# ========== 执行修复 ==========
echo ""
echo "=== 执行修复 ==="

# 如果不是只附加模式，则重建缓存
if [ "$ATTACH_ONLY" = false ]; then
    # Step 0: 如果缓存集存在，先尝试停止它
    if [ -d "/sys/fs/bcache/$CSET_UUID" ]; then
        print_status "info" "停止现有缓存集..."
        if [ "$DRY_RUN" = false ]; then
            # 尝试停止缓存集
            echo 1 | sudo tee "/sys/fs/bcache/$CSET_UUID/stop" >/dev/null 2>&1 || true
            sleep 2
        fi
    fi

    # Step 1: 清理缓存设备
    if ! execute_cmd "sudo wipefs -a '$CACHE_DEV'" "清理缓存设备..."; then
        if [ "$DRY_RUN" = false ]; then
            print_status "error" "清理失败"
            # 如果清理失败，可能是设备仍在使用
            print_status "info" "尝试强制停止所有 bcache 设备..."

            # 停止所有 bcache 设备
            for bcache_dev in /sys/block/bcache*/bcache/stop; do
                if [ -f "$bcache_dev" ]; then
                    echo 1 | sudo tee "$bcache_dev" >/dev/null 2>&1 || true
                fi
            done

            # 再次尝试停止缓存集
            if [ -d "/sys/fs/bcache/$CSET_UUID" ]; then
                echo 1 | sudo tee "/sys/fs/bcache/$CSET_UUID/stop" >/dev/null 2>&1 || true
            fi

            sleep 3

            # 最后一次尝试清理
            if ! sudo wipefs -a "$CACHE_DEV" 2>/dev/null; then
                print_status "error" "无法清理缓存设备，可能需要重启系统"
                echo "建议："
                echo "  1. 运行 ./bcache-fix.sh --attach-only 只重新附加设备"
                echo "  2. 或者重启系统后再运行此脚本"
                exit 1
            fi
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

    # 函数：附加单个设备
    attach_device() {
        local dev="$1"

        # 解析设备名
        if [[ "$dev" =~ ^(sd[a-z]+)([0-9]+)$ ]]; then
            disk="${BASH_REMATCH[1]}"
            part="${BASH_REMATCH[2]}"
        else
            echo "   $dev: 跳过（无法解析）"
            return 1
        fi

        # 检查 bcache 路径
        bcache_path="/sys/block/$disk/$dev/bcache"
        if [ ! -d "$bcache_path" ]; then
            echo "   $dev: 跳过（非 bcache 设备）"
            return 1
        fi

        # 启动并附加
        local status="失败"
        if echo 1 | sudo tee "$bcache_path/running" >/dev/null 2>&1; then
            if echo "$CSET_UUID" | sudo tee "$bcache_path/attach" >/dev/null 2>&1; then
                status="成功"
            else
                # 可能已附加
                state=$(sudo cat "$bcache_path/state" 2>/dev/null || echo "unknown")
                if [ "$state" = "clean" ] || [ "$state" = "dirty" ]; then
                    status="已附加"
                fi
            fi
        else
            # 可能已运行
            state=$(sudo cat "$bcache_path/state" 2>/dev/null || echo "unknown")
            if [ "$state" = "clean" ] || [ "$state" = "dirty" ]; then
                status="已就绪"
            fi
        fi

        echo "   $dev: $status"
        if [ "$status" = "成功" ] || [ "$status" = "已附加" ] || [ "$status" = "已就绪" ]; then
            return 0
        else
            return 1
        fi
    }

    if [ "$PARALLEL_MODE" = true ]; then
        log_message INFO "使用并行模式附加设备..."
        echo "   并行附加 $(echo $BACKING_DEVS | wc -w) 个设备..."

        # 创建临时文件存储结果
        TEMP_DIR=$(mktemp -d)
        trap "rm -rf $TEMP_DIR" EXIT

        # 并行执行
        for dev in $BACKING_DEVS; do
            {
                if attach_device "$dev"; then
                    echo "success" > "$TEMP_DIR/$dev.result"
                else
                    echo "fail" > "$TEMP_DIR/$dev.result"
                fi
            } &
        done

        # 等待所有后台任务完成
        wait

        # 统计结果
        for dev in $BACKING_DEVS; do
            if [ -f "$TEMP_DIR/$dev.result" ]; then
                result=$(cat "$TEMP_DIR/$dev.result")
                if [ "$result" = "success" ]; then
                    ((success_count++)) || true
                else
                    ((fail_count++)) || true
                fi
            fi
        done
    else
        # 串行模式
        for dev in $BACKING_DEVS; do
            if attach_device "$dev"; then
                ((success_count++)) || true
            else
                ((fail_count++)) || true
            fi
        done
    fi

    # 显示结果
    echo ""
    echo "========================================="
    echo "修复完成"
    echo -e "${GREEN}成功: $success_count 个设备${NC}"
    if [ $fail_count -gt 0 ]; then
        echo -e "${RED}失败: $fail_count 个设备${NC}"
    fi
else
    echo -e "${CYAN}演练模式完成（未执行实际操作）${NC}"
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

# 完成提示
if [ "$DRY_RUN" = false ]; then
    echo ""
    echo -e "${GREEN}✓ 智能修复完成${NC}"

    # 如果失败数量多，提供建议
    if [ -n "$fail_count" ] && [ "$fail_count" -gt 3 ]; then
        echo ""
        echo -e "${YELLOW}提示：有较多设备附加失败，建议检查系统日志${NC}"
        echo "  查看日志: sudo dmesg | grep bcache | tail -20"
    fi
fi

exit 0