# LoadLight Debug Notes

## 2026-06-02: NSStatusItem 不显示

### 症状
App 在运行、MonitorEngine 正常工作（能听到提示音），但菜单栏图标不显示。

### 排查过程

1. **怀疑菜单栏溢出** → 确认不是，图标数量不多，且纯红测试图标能显示
2. **怀疑直接运行二进制 vs open 启动** → 确认用 `open xxx.app` 才能正确连接 WindowServer
3. **怀疑绿色不够亮** → 提高了 idle 状态 alpha 值（0.55→0.85），加了对比度环
4. **怀疑 SPM 构建 vs swiftc** → SPM 构建的二进制本身没问题
5. **怀疑路径空格** → 跟空格无关
6. **怀疑 bundle 的 provenance 属性** → 不用 `cp -R`，改为 `rm -rf && mkdir` 重建

### 根因 ✅

**Bundle Identifier `com.loadlight.app`** 在 Launch Services 里有异常注册（`activityTypes: NOTIFICATION#:com.loadlight.app`），导致系统阻止 NSStatusItem 渲染。

换 identifier → `com.loadlight.monitor` 后正常。

### 如果以后再遇到

1. 检查 LS 注册：`lsregister -dump | grep -i loadlight`
2. 删除异常注册：`lsregister -u /path/to/app.app`
3. 换一个全新的 bundle identifier

### 其他经验

- **不能直接运行 /Contents/MacOS/ 下的二进制**，必须用 `open xxx.app` 或 Finder 双击
- **不能用 `cp -R` 复制 .app bundle**，会带上 `com.apple.provenance` 等扩展属性，用 `rm -rf && mkdir` 重建
- **深色菜单栏**：绿色灯需要高 alpha 值才可见，idle 状态建议 > 0.80

## 2026-11-30: 红灯卡住，菜单却显示 Idle

### 症状
菜单栏图标停在红色呼吸灯的某一帧，但点开菜单显示 `State: 🟢 Idle`、CPU/GPU 都很低。红灯不会自行恢复，重启 App 才正常。

### 根因

图标只在状态**切换**的那一次写入，后续 tick 完全不管图标：

1. 红色帧由 30 fps Timer 通过 `DispatchQueue.main.async` 异步写入；转为绿灯时只写一次绿灯图片。
2. 菜单打开时，默认 runloop mode 的呼吸 Timer 暂停，但主队列的状态更新仍在继续（菜单读数会变成 Idle）。菜单栏项在 tracking 期间/结束后可能保留打开菜单前的快照帧。
3. 一旦绿灯那次写入没有真正落到菜单栏（或某个已排队的红帧晚于绿灯写入），`isRed` 已经是 `false`，`busy != isRed` 再也不会成立，图标就永久停在红色帧。

### 修复

- 每个 tick 在 idle 状态下都重新对齐绿灯图标（幂等），不再依赖一次性切换；
- 去掉呼吸帧的 `DispatchQueue.main.async`，Timer 本来就在主线程，同步绘制后红帧不可能晚于绿灯生效；
- 所有图标写入走 `setStatusImage()`，统一 `needsDisplay = true`，强制菜单栏项重绘；
- 给菜单加 `NSMenuDelegate`，`menuDidClose` 时按当前状态强制重绘，避免关闭菜单后恢复旧快照。
