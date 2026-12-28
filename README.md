# LoadLight

macOS 菜单栏 CPU/GPU 负载指示灯。闲置 🟢 绿灯，高负载 🔴 红灯呼吸。

[English](README.en.md) | 中文

## 功能

- 实时监控 CPU 和 GPU 使用率
- 实时监控下行网速（tooltip、菜单、History 曲线；网速不参与亮灯判定）
- 实时监控内存占用、Swap 用量和内存压力（内存数据不参与亮灯判定）
- 活动监视器判定为黄色或红色内存压力时，Memory 行以对应颜色底纹提示
- CPU > 75% 或 GPU > 75% 触发红灯呼吸动画
- 负载回落自动恢复绿灯（连续 3 次采样确认，避免抖动）
- 红灯持续 ≥60 秒后回落时播放一次提示音
- 点击菜单栏图标查看详细读数
- History… 窗口查看最近 5 分钟的 CPU/GPU/下行网速曲线
- App 图标即红灯本体
- macOS 13+

## 安装

```bash
git clone https://github.com/aqiqiaoqiao/loadlight.git
cd loadlight
./build.sh --run
```

或手动构建：

```bash
swift build -c release
./build.sh          # 复用已构建产物，重建 dist/LoadLight.app（含图标）
open dist/LoadLight.app
```

> 必须通过 `open dist/LoadLight.app` 启动，不要直接运行 `Contents/MacOS/LoadLight`，否则菜单栏图标不会出现（原因见 [DEBUG.md](DEBUG.md)）。

启动后会在菜单栏右侧出现绿色圆点。

## 使用

- **绿色常亮**：系统空闲
- **红色呼吸**：CPU 或 GPU 超过 75%
- **点击图标**：弹出菜单显示 CPU/GPU/内存（含 Swap）/下行网速精确读数和当前状态；内存压力偏高时 Memory 行显示黄色或红色底纹
- **History…**：打开负载曲线窗口，绿色为 CPU、红色为 GPU、蓝色为下行网速（右侧独立刻度），横向覆盖最近 5 分钟，虚线为 75% 阈值；窗口可缩放，每秒刷新

鼠标悬停在图标上会以 tooltip 显示实时 CPU/GPU 百分比和下行网速（如 `Idle — CPU 12%  GPU 5%  ↓ 1.2 MB/s`），菜单读数每秒刷新。

注意：绿灯→红灯是即时切换，红灯→绿灯需要连续 3 次采样（约 3 秒）确认，避免负载抖动导致灯光闪烁。

历史数据只保存在内存里，从 App 启动后开始累积，最多保留 5 分钟；退出后清空。

## 技术细节

- Swift 5.9 + AppKit，无第三方依赖
- CPU 采样：`host_statistics()` 获取 kernel ticks
- GPU 采样：IOKit `IOAccelerator` 服务读取 `Device Utilization %`
- 内存采样：`host_statistics64(HOST_VM_INFO64)`，已用 = App Memory + wired + compressed（`internal − purgeable` 加 wired 和压缩机页，口径与活动监视器的“已使用内存”一致）；inactive/speculative 文件缓存不计入
- Swap 采样：`sysctl(vm.swapusage)` 读取已用/总容量
- 内存压力：`sysctl(kern.memorystatus_vm_pressure_level)`，与活动监视器使用同一内核压力信号；Normal 不显示底纹，Warning 显示黄色、Critical 显示红色（不影响菜单栏指示灯）
- 图标：24×24 NSImage，径向渐变 + 环形光晕，呼吸动画 30fps
- 去抖：绿→红即时响应，红→绿需连续 3 次采样（1 秒/次）确认
- 阈值：CPU/GPU 均为 75%，菜单提示文案由代码常量生成，不会与文档漂移
- 网速采样：`sysctl(NET_RT_IFLIST2)` 读取物理网卡（`en*` / `pdp_ip*`）的接收字节，每秒差分；排除 `utun` 避免 VPN 流量双计，兼容 32 位计数器回绕并丢弃异常跳变
- 历史曲线：每秒记录一条原始读数（CPU/GPU/下行网速），滚动保留 5 分钟（约 300 点，主线程写入），窗口用 1 秒定时器重绘；采样间隔超过 10 秒（如睡眠唤醒）处断线不连线
- 曲线刻度：CPU/GPU 用左轴 0–100%，网速用右轴自动取整刻度（1/2/5×10ⁿ，最小 1 KB/s）
- App 图标：`Scripts/generate_icon.swift` 渲染红灯并生成 `Resources/AppIcon.icns`，`build.sh` 打包时拷入 bundle

## 退出

点击菜单栏图标 → Quit，或 `pkill LoadLight`。

## 许可证

[MIT](LICENSE)
