<h1 align="center">
  <img src="src/edison/Resources/AppIcon.png" width="96" alt="">
  <br>edison
</h1>

<p align="center">
  从菜单栏到桌面，随时查看 Mac 负载、电量和 AI 额度。
</p>

<p align="center">
  <a href="#安装">安装</a> · <a href="docs/guide.md">使用指南</a> · <a href="docs/privacy.md">数据与权限</a> · <a href="#开发与验证">开发</a>
</p>

<p align="center">
  <img src="assets/dashboard-glass/panels.png" width="800" alt="左边是 edison 菜单栏面板，右边是自动隐藏的侧边栏，均显示系统曲线、电池、额度与待办">
  <br><sub>菜单栏面板与侧边栏 · 示例数据 · <a href="assets/dashboard-glass/light.png">浅色</a> / <a href="assets/dashboard-glass/dark.png">深色</a></sub>
</p>

## 安装

适用于搭载 **Apple 芯片**、运行 **macOS 26 或更新版本** 的 Mac。构建前请安装带有 macOS 26 或更新 SDK 的 Xcode 或 Command Line Tools。建议在不参与云同步的本地目录中构建。

```sh
git clone https://github.com/chenguanrui0112-ui/mac-status-monitor.git
cd mac-status-monitor
./src/edison/Scripts/build-app.sh
open -R outputs/edison.app
```

在 Finder 里把选中的 `edison.app` 拖入「应用程序」，双击打开。脚本生成的是本机签名（ad hoc）应用，仓库暂未提供 Apple 公证安装包。

- **看系统负载**　点菜单栏的 edison 图标，悬停在 CPU、GPU 或内存曲线上查看采样值。点右上角电量可查看功耗与电池状态。
- **随时调出侧边栏**　按 <kbd>⌃ Control</kbd> + <kbd>⌥ Option</kbd> + <kbd>E</kbd>，或把指针停在屏幕右边缘中段。点图钉可保持展开。
- **选择桌面卡片**　首次启动只显示系统资源。点菜单栏面板的齿轮，进入「桌面小组件」，勾选需要的卡片。它们由 edison 管理，退出应用后会一起关闭。

## 六张桌面卡片

<p align="center">
  <img src="assets/widgets/six-public.png" width="768" alt="天气预报、待办与久坐、系统资源、电池与耳机、屏幕使用时间、工具额度，按两列三行排列">
  <br><sub>SwiftUI 离屏演示使用合成数据。菜单、滚动列表和玻璃背景为静态示意。</sub>
</p>

拖动上沿移动卡片，右键可锁定位置。默认外观会随桌面焦点在彩色与单色间切换。也可以在设置里固定一种外观。

| 卡片 | 常用操作 |
| --- | --- |
| 天气 | 点地名选择城市，或跟随当前位置查看未来六小时的预报。 |
| 待办与久坐 | 新建或完成提醒事项。点「拉伸」重新开始 45 分钟计时。 |
| 系统资源 | 查看 CPU、GPU、内存、温度和开机时长。 |
| 电池与耳机 | 查看 Mac 电量、功耗和系统上报的 AirPods 电量。 |
| 屏幕使用时间 | 在 iPhone、全部设备、其他设备和这台 Mac 之间切换。 |
| 工具额度 | 看 Codex、Gemini 和 YouTu 的剩余额度，悬停查看重置时间，点击刷新。 |

在菜单栏面板里点 [Codex](assets/ai-quota/codex.png) 或 [Gemini](assets/ai-quota/gemini.png) 图标，还能查看 7、30 或 90 天的 Token 趋势。两者分别使用本机 Codex 客户端和 Antigravity CLI，具体统计范围见[用量说明](docs/guide.md#工具额度和用量历史)。

## 数据与权限

- **系统状态**可以直接查看，无需完全磁盘访问权限。首次运行会请求久坐通知权限，首次打开菜单栏面板会尝试注册登录启动项，可在设置中关闭。
- **屏幕使用时间**需要完全磁盘访问权限来读取受保护的本机记录。此权限覆盖的文件远多于统计所需，其他五张卡片都可以在未授权时使用。iPhone 还需要开启「在设备之间共享」，数据可能延迟。[查看配置步骤](docs/guide.md#配置跨设备使用时间)
- **天气、工具额度与 App Store 图标查询**会用到网络，图标查询可以关闭。提醒事项、蓝牙和位置按功能请求权限。完整的数据来源、缓存期限及第三方许可见[数据与权限](docs/privacy.md)。

温度、GPU、耳机和电池读数受硬件与系统版本影响。屏幕使用时间依赖 Biome 内部格式，「立即充满电」使用私有 PowerUI 接口，系统更新可能影响这两项功能。

## 开发与验证

```sh
swift test --package-path src/edison
sh src/edison/Scripts/check-probes.sh
./src/edison/Scripts/build-app.sh
```

<details>
<summary>同步目录签名报错或找不到测试宿主</summary>

同步服务可能给测试包或应用添加 Finder 元数据，导致严格签名检查报告 `resource fork, Finder information, or similar detritus not allowed`。遇到这种情况，请在非同步目录重新检出并构建。若只需要运行测试，仍支持原生构建模式的 Swift 工具链也可以使用以下命令。

```sh
swift test --build-system native --package-path src/edison
```

如果只安装了 Command Line Tools，且 `xcrun --find xctest` 找不到测试宿主，可使用仓库内的 Swift Testing 脚本。

```sh
sh src/edison/Tests/Support/swift-test-clt.sh
```

</details>

[应用源码](src/edison/Sources/EdisonApp) · [充电支持](src/edison/Sources/ChargingSupport) · [单元测试](src/edison/Tests/EdisonAppTests) · [构建脚本](src/edison/Scripts) · [标签校验工作流](.github/workflows/validate-tag.yml)
