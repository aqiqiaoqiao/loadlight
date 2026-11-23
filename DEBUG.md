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
