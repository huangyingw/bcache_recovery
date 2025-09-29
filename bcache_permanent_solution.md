# bcache 永久解决方案和快速修复指南

## 问题总结
缓存设备（nvme0n1p3）的优先级数据在每次重启后损坏，导致 bcache 无法初始化。即使在 writethrough 模式下也会发生。

## 一、如何预防/避免此问题

### 方案 A：完全不使用 bcache（最彻底）
如果 bcache 持续不稳定，可以考虑：
1. 直接使用原始分区，放弃缓存加速
2. 使用其他缓存方案（如 dm-cache、LVM cache）

### 方案 B：使用 RAM 磁盘作为缓存（实验性）
```bash
# 创建 RAM 磁盘作为缓存（重启后丢失，但不会损坏）
sudo modprobe brd rd_nr=1 rd_size=8388608  # 8GB RAM disk
sudo make-bcache -C /dev/ram0 --cset-uuid=85414e69-9015-464d-91df-86c4cc1c9e13
```

### 方案 C：定期备份缓存超级块（预防性）
```bash
# 在缓存正常时备份
sudo dd if=/dev/nvme0n1p3 of=/root/bcache_cache_backup.img bs=1M count=100

# 需要时恢复
sudo dd if=/root/bcache_cache_backup.img of=/dev/nvme0n1p3 bs=1M count=100
```

## 二、快速安全修复方案

### 自动修复脚本（推荐）
```bash
#!/bin/bash
# 文件：/usr/local/bin/bcache-fix.sh

echo "========================================="
echo "bcache 快速修复工具"
echo "========================================="

# 配置
CACHE_DEV="/dev/nvme0n1p3"
CSET_UUID="85414e69-9015-464d-91df-86c4cc1c9e13"
BACKING_DEVS="sda2 sdb2 sdc2 sdd2 sde2 sdf1 sdg1 sdh1 sdi1 sdj2 sdk1 sdl1"

# 1. 检查当前状态
echo "1. 检查当前状态..."
if ls /dev/bcache* >/dev/null 2>&1; then
    echo "   ✓ bcache 设备存在"
    echo "   当前 bcache 设备："
    ls -la /dev/bcache* | grep -v "^d"
    echo "   是否继续修复？(y/n)"
    read answer
    if [ "$answer" != "y" ]; then
        echo "   退出修复"
        exit 0
    fi
fi

# 2. 清理缓存设备
echo "2. 清理并重建缓存..."
echo "   警告：这将清除缓存设备上的所有缓存数据（不影响实际数据）"
echo "   继续？(y/n)"
read answer
if [ "$answer" != "y" ]; then
    echo "   退出修复"
    exit 1
fi

sudo wipefs -a $CACHE_DEV
sudo make-bcache -C $CACHE_DEV --cset-uuid=$CSET_UUID

# 等待缓存集创建
sleep 3

# 3. 检查缓存集是否创建成功
if [ ! -d /sys/fs/bcache/$CSET_UUID ]; then
    echo "   ✗ 缓存集创建失败"
    exit 1
fi
echo "   ✓ 缓存集创建成功"

# 4. 附加后备设备
echo "3. 附加后备设备..."
success_count=0
fail_count=0

for dev in $BACKING_DEVS; do
    disk=${dev%?}
    if [ -f /sys/block/$disk/$dev/bcache/running ]; then
        echo -n "   $dev: "

        # 启动设备
        echo 1 > /sys/block/$disk/$dev/bcache/running 2>/dev/null

        # 附加到缓存集
        echo $CSET_UUID > /sys/block/$disk/$dev/bcache/attach 2>/dev/null

        # 检查是否成功
        if [ -f /sys/block/$disk/$dev/bcache/state ]; then
            state=$(cat /sys/block/$disk/$dev/bcache/state)
            echo "✓ (状态: $state)"
            ((success_count++))
        else
            echo "✗"
            ((fail_count++))
        fi
    else
        echo "   $dev: 未找到 bcache 后备设备"
        ((fail_count++))
    fi
done

# 5. 显示结果
echo ""
echo "========================================="
echo "修复完成"
echo "成功: $success_count 个设备"
echo "失败: $fail_count 个设备"
echo ""
echo "当前 bcache 设备："
ls -la /dev/bcache* 2>/dev/null | grep -v "^d" || echo "无"
echo "========================================="
```

### 使用方法：
```bash
# 保存脚本
sudo nano /usr/local/bin/bcache-fix.sh

# 添加执行权限
sudo chmod +x /usr/local/bin/bcache-fix.sh

# 运行修复
sudo /usr/local/bin/bcache-fix.sh
```

## 三、系统启动时自动修复

### 创建 systemd 服务（可选）
```bash
sudo cat << 'EOF' > /etc/systemd/system/bcache-autofix.service
[Unit]
Description=Auto fix bcache on boot
After=local-fs-pre.target
Before=local-fs.target

[Service]
Type=oneshot
ExecStart=/bin/bash -c 'if ! ls /dev/bcache* >/dev/null 2>&1; then /usr/local/bin/bcache-fix.sh --auto; fi'
RemainAfterExit=yes

[Install]
WantedBy=local-fs.target
EOF

# 启用服务
sudo systemctl enable bcache-autofix.service
```

## 四、监控脚本
```bash
#!/bin/bash
# 文件：/usr/local/bin/bcache-status.sh

echo "=== bcache 状态监控 ==="
echo ""

# 检查缓存设备
echo "缓存设备状态："
if sudo bcache-super-show /dev/nvme0n1p3 2>/dev/null | grep -q "cset.uuid"; then
    echo "  nvme0n1p3: ✓ 正常"
    sudo bcache-super-show /dev/nvme0n1p3 2>/dev/null | grep cset.uuid
else
    echo "  nvme0n1p3: ✗ 异常或未初始化"
fi

echo ""
echo "bcache 块设备："
if ls /dev/bcache* >/dev/null 2>&1; then
    ls -la /dev/bcache* | grep -v "^d" | wc -l | xargs echo "  数量:"
    ls -la /dev/bcache* | grep -v "^d"
else
    echo "  无 bcache 设备"
fi

echo ""
echo "后备设备状态："
for dev in sda2 sdb2 sdc2 sdd2 sde2 sdf1 sdg1 sdh1 sdi1 sdj2 sdk1 sdl1; do
    disk=${dev%?}
    if [ -f /sys/block/$disk/$dev/bcache/state ]; then
        state=$(cat /sys/block/$disk/$dev/bcache/state 2>/dev/null)
        mode=$(cat /sys/block/$disk/$dev/bcache/cache_mode 2>/dev/null | grep -o '\[.*\]' | tr -d '[]')
        echo "  $dev: 状态=$state, 模式=$mode"
    fi
done
```

## 五、长期建议

1. **考虑硬件问题**：
   - Samsung 970 EVO 可能有固件问题
   - 考虑更新 NVMe 固件
   - 或更换缓存设备

2. **使用更稳定的配置**：
   - 减小缓存大小（当前 195GB 较大）
   - 使用专门的小分区作缓存（如 32-64GB）

3. **备选方案**：
   - LVM cache（更成熟稳定）
   - dm-cache（内核原生支持）
   - ZFS（如果需要高级功能）

## 六、紧急恢复命令（快速参考）

```bash
# 快速修复（一键执行）
sudo wipefs -a /dev/nvme0n1p3 && \
sudo make-bcache -C /dev/nvme0n1p3 --cset-uuid=85414e69-9015-464d-91df-86c4cc1c9e13 && \
sleep 3 && \
for dev in sda2 sdb2 sdc2 sdd2 sde2 sdf1 sdg1 sdh1 sdi1 sdj2 sdk1 sdl1; do \
    d=${dev%?}; \
    [ -f /sys/block/$d/$dev/bcache/running ] && \
    echo 1 > /sys/block/$d/$dev/bcache/running && \
    echo 85414e69-9015-464d-91df-86c4cc1c9e13 > /sys/block/$d/$dev/bcache/attach; \
done

# 检查状态
ls -la /dev/bcache*
```

## 注意事项

⚠️ **重要**：
- writethrough 模式已经保证数据安全（没有脏数据）
- 重建缓存只会丢失缓存的热数据，不影响实际存储的数据
- 每次修复都是安全的，但会降低一段时间的读取性能（缓存需要重新预热）