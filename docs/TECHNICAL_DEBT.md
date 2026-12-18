# 技术债留档（Technical Debt Register）

> 更新时间：2026-12-18
> 说明：以下三项经评估后暂不进入当前开发批次，作为技术债留档，后续按优先级排期处理。
> 本次开发批次内容（以最终合并到 main 的 git 历史为准）：播放器系统能力（真实亮度/音量/震动、后台播放/AVSession、音频焦点、自动下一集）、Jellyfin 转码回退与音频/列表增强、WebDAV 海报缓存 302/淘汰、Download 应用专属目录本地媒体库。
> 字幕相关体验（内嵌字幕系统渲染、ASS 样式还原、GBK 编码等）经用户确认暂缓，不在本台账展开。

---

## TD-01 折叠屏 / 多形态设备适配

**现状**
- 已创建并验证三台折叠形态模拟器：
  - `pura_x`（widefold，2584×1828，折叠外屏 1264×1848）
  - `pura_x_max`（triplefold，3184×2232，单屏 1140×2442）
  - `pura_x_view`（foldable，2210×2416，外屏 1080×2444）
- 应用能在上述设备启动、浏览、播放，但布局仍按手机单列拉伸。

**问题清单**
1. 首页/列表/详情页在全宽大屏上没有最大内容宽度、双栏/三栏媒体库网格或分栏详情，信息密度低、留白大。
2. 折叠屏铰链/挖孔/圆角安全区未避让（当前 safe area 仍为 `ZERO_INSETS`），极端挖孔/折叠态可能被遮挡。
3. 形态切换（展开/折叠/半折叠/三折叠单屏↔全屏）时的断点与重新布局未专门适配。
4. 宽折叠（widefold）默认即横屏 2584×1828，横屏拇指播控/手势尚未在该形态实测。
5. 模拟器 `devecocli emulator rotate left|right` 在折叠机返回成功但系统方向不变，需真机确认 `auto_rotation` 行为与主动方向控制方案。

**后续方向 / 验收建议**
- 引入响应式断点（基于窗口宽度 vp）：手机单列；≥600vp 双栏/限宽；≥900vp 三栏 + 详情分栏。
- 接入系统安全区/窗口避让区域（`window.getWindowAvoidArea` / `expandSafeArea`），移除 `ZERO_INSETS` 硬编码。
- 监听窗口尺寸/折叠状态变化（`display.on('foldStatusChange')` / `window.on('windowSizeChange')`），做断点切换与播放器形态适配。
- 在 `pura_x`、`pura_x_max`、`pura_x_view` 上逐页截图回归展开/折叠/横竖屏状态。

---

## TD-02 SMB2/3 数据源实现

**现状**
- `entry/src/main/ets/datasource/SmbProvider.ets` 仅为占位实现，浏览/播放均直接抛出“下一阶段”错误；`SourceManager` 已注册，UI 添加表单已有 SMB 类型入口（提示占位）。
- 鸿蒙 NEXT 无原生 SMB API。

**问题清单**
1. 无 SMB2/3 协议客户端（Negotiate / SessionSetup NTLMv2 / TreeConnect / Create / Read / QueryDirectory / Close）。
2. 需在纯 ArkTS 中使用 `@ohos.net.socket` TCPSocket，并自行实现 MD4、HMAC-MD5、NTLMv2 认证与消息签名/加密协商；大文件随机读（seek）与 Range 需映射到 SMB READ。
3. SMB 来源的媒体库/海报/字幕/NFO 刮削需复用 WebDAV 的索引思路，或至少先实现只读浏览 + 直读播放。
4. 需要 SMB 测试服务（Samba / Windows 共享）与端口 445 转发测试环境。

**后续方向 / 验收建议**
- 独立分支实现只读 SMB2/3：连接、NTLMv2 登录、列共享/目录、文件读取（支持偏移/长度）并接入 `SmbProvider.list/resolve`。
- 用 `@ohos.net.socket` 读写拆包/合并做完整单元测试；先保证 H.264 文件可播放，再扩展媒体库索引与 SMB1 兼容判定（不支持则明确提示）。
- 在模拟器上用主机 Samba 服务验证浏览、播放、字幕/续播。

---

## TD-03 安全与发布准备

**现状**
- WebDAV 账号密码与 Jellyfin Token 以明文 JSON 存于应用沙箱 `files/sources.json`。
- `build-profile.json5` 的 `signingConfigs` 为空，本地 `devecocli build` 产出未签名包，调试/模拟器依赖 `devecocli run` 自动安装；无法直接用于真机分发或上架。
- 自动化测试与 CI 缺失；README 部分内容落后于已合并功能（字幕渲染、海报缓存、多形态模拟器、播放器系统能力等）。
- 部分死代码与细节待清理（如字幕自渲染改造后 NativePlayer 中不再调用的旧外挂挂载辅助方法）。

**问题清单**
1. 凭据明文存储存在被备份/调试导出泄露的风险。
2. 缺少签名配置与发布构建说明，无法产出正式签名 HAP/APP 包。
3. 无自动化回归测试（仅手动模拟器点按 + hilog 验证）。
4. 文案与配色硬编码（中文直接写在 ArkTS 中、颜色值分散），未统一 i18n/主题资源。
5. 工程文档（README 支持列表/工程结构/已知限制）需要随功能迭代更新。

**后续方向 / 验收建议**
- 凭据迁移至 Asset Store Kit / HUKS 加密存储，`SourceManager` 增加迁移逻辑与兼容读取，日志脱敏检查。
- 补充 `signingConfigs` 模板与发布构建/签名说明；验证 `devecocli build` 可产出正式包。
- 建立最小回归脚本（关键数据源 API、播放器状态机、列表/搜索/收藏烟测）并接入 CI（GitHub Actions/HarmonyOS CI）。
- 抽取主题色板与字符串资源，逐步替换硬编码；同步更新 README 与工程结构图，清理遗留死代码。

---

## 附录：开发环境备忘（非应用缺陷）

- `devecocli emulator start <name>` 进程不保活，可通过 WMI `Win32_Process.Create` 启动 `Emulator.exe -start <name> -bootmode snapshot`。
- `devecocli emulator list --format json` 的 serial 映射在同时启动多个实例时可能错位，以 `devecocli device list` 与设备内 `param get ohos.qemu.hvd.name` 为准。
- 当前 4 台模拟器：`lumen_phone`(5555)、`pura_x`(5557)、`pura_x_view`(5559)、`pura_x_max`(5561)；主机 RAM 约 33GB，同时运行 4 台需留意内存占用。
- 应用私有目录与 Download 公共目录对 `hdc shell`(uid 2000) 不可写，验证 Download 媒体库需通过应用自身访问或文件管理器操作。
- 主机测试服务：Jellyfin 12.4.0 `http://127.0.0.1:8096`（admin / LumenTest123!）、WebDAV `http://127.0.0.1:8899`（davuser / DAVtest123!，root `C:\work\1\test-videos`）。
