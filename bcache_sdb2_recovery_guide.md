# bcache 设备恢复指南

## 问题描述
日期：2025-09-14

### 初始症状
- 系统重启后所有 bcache 设备无法正常创建
- 系统日志显示：`device already registered` 但没有生成 /dev/bcache* 设备
- 设备因缓存脏数据而被自动停止
- 无法直接挂载 bcache 设备

### 根本原因
- 缓存设备（nvme0n1p3）中存在脏数据（writeback 模式下未写回到后备设备的数据）
- 系统重启时，为防止数据丢失，bcache 自动停止了所有相关设备（"stop_when_cache_set_failed"）
- 重启后缓存设备的 bcache 超级块损坏或无法访问（显示 "bad magic"）
- 虽然所有后备设备在启动时都成功注册（显示 "device already registered"），但由于缓存集无法恢复，无法创建 bcache 块设备
- 解决关键：放弃缓存中的脏数据（接受可能的数据损失），使用后备设备期望的原始 UUID 重建干净的缓存集

## 临时解决方案

### 绕过 bcache 层直接访问数据

由于 bcache 设备在数据开始位置有 8KB 的元数据头，需要创建带偏移的 loop 设备来访问实际数据。

#### 步骤

1. **创建带偏移的 loop 设备**
   ```bash
   # bcache 元数据占用前 8192 字节（8KB）
   sudo losetup --show -f -o 8192 /dev/sdb2
   # 输出：/dev/loop25（设备号可能不同）
   ```

2. **解密 LUKS 加密层**
   ```bash
   # 使用密钥文件解密
   sudo cryptsetup luksOpen --key-file /etc/luks-keys/keyfile /dev/loop25 sdb2_recovery

   # 或使用交互式密码
   sudo cryptsetup luksOpen /dev/loop25 sdb2_recovery
   ```

3. **挂载文件系统**
   ```bash
   # 创建挂载点
   sudo mkdir -p /mnt/sdb2_recovery

   # 挂载解密后的设备
   sudo mount /dev/mapper/sdb2_recovery /mnt/sdb2_recovery
   ```

4. **验证数据访问**
   ```bash
   # 检查挂载状态
   df -h /mnt/sdb2_recovery

   # 列出文件
   ls -la /mnt/sdb2_recovery
   ```

### 数据备份建议

在修复 bcache 问题之前，建议先备份重要数据：

```bash
# 备份重要目录（示例）
rsync -avP /mnt/sdb2_recovery/important_data/ /backup/location/
```

### 清理步骤

完成数据访问后的清理：

```bash
# 卸载文件系统
sudo umount /mnt/sdb2_recovery

# 关闭 LUKS 设备
sudo cryptsetup luksClose sdb2_recovery

# 移除 loop 设备
sudo losetup -d /dev/loop25
```

## 永久修复方案（已实施成功）

### 成功的解决方案：使用原始 UUID 重建缓存集

#### 问题诊断
1. 检查所有后备设备的缓存集 UUID：
   ```bash
   sudo bcache-super-show /dev/sdX | grep cset.uuid
   # 所有设备都关联到旧 UUID：85414e69-9015-464d-91df-86c4cc1c9e13
   ```

2. 检查缓存设备的状态：
   ```bash
   sudo bcache-super-show /dev/nvme0n1p3
   # 显示新的缓存集 UUID：2bd4e06a-b134-48e8-958c-fec7960302cf
   ```

#### 修复步骤

1. **备份当前状态**
   ```bash
   sudo bcache-super-show /dev/nvme0n1p3 > /tmp/nvme0n1p3_bcache_info.txt
   ```

2. **停止当前缓存集**
   ```bash
   echo 1 | sudo tee /sys/fs/bcache/2bd4e06a-b134-48e8-958c-fec7960302cf/stop
   ```

3. **清理缓存设备**
   ```bash
   sudo wipefs -a /dev/nvme0n1p3
   ```

4. **使用旧 UUID 重建缓存集**
   ```bash
   sudo make-bcache -C /dev/nvme0n1p3 --cset-uuid=85414e69-9015-464d-91df-86c4cc1c9e13
   ```

5. **注册缓存设备**
   ```bash
   echo /dev/nvme0n1p3 | sudo tee /sys/fs/bcache/register
   ```

6. **注册所有后备设备**
   ```bash
   for dev in /dev/sda2 /dev/sdb2 /dev/sdc2 /dev/sdd2 /dev/sde2 /dev/sdf1 /dev/sdg1 /dev/sdh1 /dev/sdi1 /dev/sdj2 /dev/sdk1 /dev/sdl1; do
       echo $dev | sudo tee /sys/fs/bcache/register
       sleep 1
   done
   ```

7. **处理未自动附加的设备**（如 sda2 和 sdb2）

   对于未自动创建 bcache 设备的分区，需要手动启动并附加：
   ```bash
   # 查找设备的 sysfs 路径
   find /sys -path "*sda2*bcache" -type d

   # 启动设备（以 sda2 为例）
   echo 1 | sudo tee /sys/devices/.../sda/sda2/bcache/running

   # 附加到缓存集
   echo 85414e69-9015-464d-91df-86c4cc1c9e13 | sudo tee /sys/devices/.../sda/sda2/bcache/attach
   ```

#### 验证修复结果
```bash
# 检查所有 bcache 设备
ls -la /dev/bcache*

# 验证设备映射
lsblk -o NAME,SIZE,TYPE,FSTYPE | grep bcache

# 测试数据访问
sudo cryptsetup luksOpen --key-file /etc/luks-keys/keyfile /dev/bcacheX test_device
sudo mount /dev/mapper/test_device /mnt/test
df -h /mnt/test
```

## 重要提示

- **数据安全**：在进行任何修复操作前，务必先备份重要数据
- **缓存脏数据**：当前缓存中可能有未写入的数据，需要谨慎处理
- **密钥管理**：确保 LUKS 密钥文件 `/etc/luks-keys/keyfile` 的安全

## 最终恢复结果

### 成功恢复的所有 12 个 bcache 设备

| 设备 | 容量 | 源分区 | 加密状态 | 说明 |
|------|------|--------|----------|------|
| bcache0 | 16.3T | sdb2 | LUKS 加密 | 数据已验证完整 |
| bcache1 | 2.6T | sdj2 | LUKS 加密 | 正常 |
| bcache2 | 4.5T | sdk1 | LUKS 加密 | 正常 |
| bcache3 | 3.6T | sdl1 | LUKS 加密 | 正常 |
| bcache4 | 4.5T | sdh1 | LUKS 加密 | 正常 |
| bcache5 | 4.5T | sdf1 | LUKS 加密 | 正常 |
| bcache6 | 4.5T | sdg1 | LUKS 加密 | 正常 |
| bcache7 | 3.6T | sdi1 | LUKS 加密 | 正常 |
| bcache8 | 14.5T | sda2 | LUKS 加密 | 有分区表 |
| bcache9 | 16.3T | sdc2 | LUKS 加密 | 正常 |
| bcache10 | 2.6T | sdd2 | LUKS 加密 | 正常 |
| bcache11 | 3.5T | sde2 | LUKS 加密 | 正常 |

### 关键技术信息

- 缓存设备：/dev/nvme0n1p3（195.3G）
- 缓存集 UUID：85414e69-9015-464d-91df-86c4cc1c9e13
- 缓存模式：大部分为 writeback，部分为 writethrough
- LUKS 密钥文件：/etc/luks-keys/keyfile

## 故障排查命令

```bash
# 查看 bcache 状态
sudo bcache-super-show /dev/sdX | grep -E "uuid|state|mode"

# 查看系统日志中的错误
sudo dmesg | grep -E "bcache.*error|bcache.*fail|Couldn't find uuid"

# 查看 bcache 系统信息
ls -la /sys/fs/bcache/

# 检查设备状态和映射
lsblk -o NAME,TYPE,SIZE,FSTYPE,UUID | grep -E "bcache|sd"

# 查看设备的运行状态
cat /sys/block/sdX/sdX2/bcache/running
cat /sys/block/sdX/sdX2/bcache/state

# 检查哪些设备已成功附加
sudo dmesg | grep "Caching.*as bcache"
```

## 经验总结

1. **脏数据导致的保护性停止** - writeback 模式下缓存中的脏数据在异常重启时会触发 bcache 的保护机制
2. **wipefs 清理缓存是关键步骤** - 使用 `wipefs -a /dev/nvme0n1p3` 清理损坏的缓存，放弃脏数据但恢复系统可用性
3. **必须使用正确的 UUID 重建** - 使用 `make-bcache -C /dev/nvme0n1p3 --cset-uuid=<原始UUID>` 指定后备设备期望的 UUID
4. **部分设备需要手动干预** - 某些设备（如 sda2、sdb2）需要手动设置 running=1 并附加到缓存集
5. **权衡数据完整性与可用性** - 在这种情况下，放弃缓存中的脏数据是恢复系统的必要代价

## 预防措施

1. **强烈建议使用 writethrough 模式**
   - 只影响写入性能，读取性能保持不变
   - 完全避免脏数据问题，大幅提升数据安全性
   - 设置方法：`echo writethrough > /sys/block/bcacheX/bcache/cache_mode`
   - 对于重要数据，这是最佳选择

2. **如果必须使用 writeback 模式**
   - 定期刷新脏数据：`echo 0 > /sys/block/bcacheX/bcache/writeback_percent`
   - 设置更短的写回延迟：`echo 10 > /sys/block/bcacheX/bcache/writeback_delay`
   - 在关机前手动刷新所有脏数据

3. **系统管理**
   - 确保 UPS 电源保护，避免突然断电
   - 始终正常关机，给 bcache 时间写回脏数据
   - 定期监控脏数据量：`cat /sys/block/bcacheX/bcache/dirty_data`