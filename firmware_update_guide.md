# Samsung 970 EVO 固件更新指南

## 当前固件信息
- **型号**: Samsung SSD 970 EVO 1TB
- **当前固件**: 2B2QEXE7
- **序列号**: S467NX0KA05353W

## Linux 下更新方法

### 方法 1: 使用 fwupd（推荐但目前无更新）
```bash
# 已安装工具
sudo apt install fwupd nvme-cli

# 刷新固件数据库
sudo fwupdmgr refresh

# 检查更新
sudo fwupdmgr get-updates

# 结果：当前 Linux 固件库中没有新版本
```

### 方法 2: 使用 Samsung 官方 ISO（需要制作启动盘）

1. **下载 Samsung SSD Firmware ISO**
   - 访问：https://semiconductor.samsung.com/consumer-storage/support/tools/
   - 搜索 970 EVO
   - 下载最新固件 ISO

2. **制作启动 U 盘**
   ```bash
   # 假设 ISO 文件名为 Samsung_SSD_970_EVO_3B2QEXE7.iso
   # U 盘设备为 /dev/sdX（请确认正确的设备）
   sudo dd if=Samsung_SSD_970_EVO_3B2QEXE7.iso of=/dev/sdX bs=4M status=progress
   sync
   ```

3. **更新流程**
   - 重启系统，从 U 盘启动
   - 按提示选择要更新的 SSD
   - 等待更新完成（约 2-3 分钟）
   - 重启系统

### 方法 3: 使用 Windows（最稳定）

1. **准备 Windows 环境**
   - 可以使用 Windows PE 或双系统

2. **下载 Samsung Magician**
   - 官网：https://semiconductor.samsung.com/consumer-storage/support/tools/
   - 下载并安装 Samsung Magician 软件

3. **更新步骤**
   - 运行 Samsung Magician
   - 选择"Firmware Update"
   - 如果有新版本会自动检测
   - 点击更新并重启

## 固件版本历史

- **2B2QEXE7**: 您当前的版本（2019 年）
- **3B2QEXE7**: 修复性能问题（2020 年）
- **4B2QEXE7**: 最新版本（2021 年）

## 注意事项

⚠️ **更新前必须**：
1. **备份所有重要数据**（已完成 ✓）
2. 确保电源稳定，最好使用 UPS
3. 不要在更新过程中断电或强制关机
4. 更新后可能需要重建 bcache

## 更新后操作

如果 bcache 出现问题，使用修复脚本：
```bash
sudo /media/nvme/myproject/git/tools/bcache_recovery/bcache-fix.sh
```

## 建议

由于 Linux 下 fwupd 暂时没有更新，建议：

1. **方案 A**：使用 Samsung 官方 ISO 制作启动盘更新
2. **方案 B**：如果有 Windows 双系统，使用 Samsung Magician
3. **方案 C**：暂时保持当前固件，等待 fwupd 支持

您的固件 2B2QEXE7 虽然较旧，但如果系统稳定，也可以暂不更新。