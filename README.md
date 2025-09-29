# bcache 恢复问题深入研究

## 文件夹说明
这个文件夹专门用于深入讨论和记录 bcache 设备恢复的问题、解决方案和相关经验。

## 问题背景
- **发生时间**: 2025-09-14
- **问题表现**: 系统重启后所有 bcache 设备无法正常创建
- **影响范围**: 12 个 bcache 设备，总计约 80TB 数据
- **根本原因**: 缓存设备中的脏数据导致保护性停止

## 文件列表

### 1. 核心文档
- `bcache_sdb2_recovery_guide.md` - 完整的恢复指南和解决方案
  - 问题诊断过程
  - 临时解决方案（loop 设备方法）
  - 永久解决方案（重建缓存集）
  - 预防措施和最佳实践

### 2. 会话记录
- `bcache_recovery_session_20250914.jsonl` - 完整的问题解决对话记录
  - 包含所有诊断步骤
  - 试错过程
  - 最终成功的解决方案

### 3. 备份文件
- `/tmp/sdb2_bcache_header_backup.bin` - sdb2 的 bcache 头部备份（如需要可恢复）
- `/tmp/nvme0n1p3_bcache_info.txt` - 缓存设备的原始信息备份

## 关键知识点

### bcache 架构
```
[后备设备] <---> [bcache 层] <---> [缓存设备]
   HDD             /dev/bcacheX        SSD
```

### 关键 UUID
- **缓存集 UUID**: 85414e69-9015-464d-91df-86c4cc1c9e13
- **缓存设备**: /dev/nvme0n1p3

### 设备映射表
| bcache设备 | 容量 | 后备设备 | 用途 |
|-----------|------|----------|------|
| bcache0 | 16.3T | sdb2 | 主存储 |
| bcache1 | 2.6T | sdj2 | 数据盘 |
| bcache2 | 4.5T | sdk1 | 数据盘 |
| bcache3 | 3.6T | sdl1 | 数据盘 |
| bcache4 | 4.5T | sdh1 | 数据盘 |
| bcache5 | 4.5T | sdf1 | 数据盘 |
| bcache6 | 4.5T | sdg1 | 数据盘 |
| bcache7 | 3.6T | sdi1 | 数据盘 |
| bcache8 | 14.5T | sda2 | 主存储 |
| bcache9 | 16.3T | sdc2 | 主存储 |
| bcache10 | 2.6T | sdd2 | 数据盘 |
| bcache11 | 3.5T | sde2 | 数据盘 |

## 经验教训

### 1. 脏数据问题
- writeback 模式虽然性能好，但存在数据丢失风险
- 异常重启时缓存中的脏数据可能导致系统保护性停止

### 2. 解决策略
- 权衡：数据完整性 vs 系统可用性
- 本案例选择了放弃缓存中的脏数据以恢复系统

### 3. 预防建议
- **强烈推荐 writethrough 模式**
  - 只影响写性能，读性能不变
  - 完全避免脏数据问题
- 配置 UPS 避免意外断电
- 定期监控脏数据量

## 常用命令

### 诊断命令
```bash
# 查看 bcache 超级块
sudo bcache-super-show /dev/sdX

# 查看缓存集状态
ls -la /sys/fs/bcache/

# 查看设备映射
lsblk -o NAME,SIZE,TYPE,FSTYPE | grep bcache
```

### 恢复命令
```bash
# 重建缓存集（指定 UUID）
sudo make-bcache -C /dev/nvme0n1p3 --cset-uuid=85414e69-9015-464d-91df-86c4cc1c9e13

# 注册设备
echo /dev/sdX | sudo tee /sys/fs/bcache/register

# 手动启动设备
echo 1 | sudo tee /sys/block/sdX/sdX2/bcache/running

# 附加到缓存集
echo <UUID> | sudo tee /sys/block/sdX/sdX2/bcache/attach
```

### 模式切换
```bash
# 切换到 writethrough（推荐）
echo writethrough > /sys/block/bcacheX/bcache/cache_mode

# 查看当前模式
cat /sys/block/bcacheX/bcache/cache_mode
```

## 未来改进

1. 编写自动化恢复脚本
2. 设置监控告警系统
3. 考虑迁移到其他缓存方案（如 LVM cache）
4. 定期备份 bcache 配置信息

## 参考资料

- [bcache 官方文档](https://www.kernel.org/doc/html/latest/admin-guide/bcache.html)
- [bcache-tools GitHub](https://github.com/g2p/bcache-tools)
- 本地恢复记录：见本文件夹内的文档

---
*最后更新: 2025-09-14*