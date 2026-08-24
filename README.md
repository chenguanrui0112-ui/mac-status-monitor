<p align="center">
  <img src="src/edison/Resources/AppIcon.svg" width="112" alt="edison 应用图标">
</p>

<h1 align="center">edison</h1>

<p align="center">
  把 Mac 的关键状态、AirPods、待办与额度安静地收进菜单栏。
</p>

<p align="center">
  <img src="https://img.shields.io/badge/macOS-26%2B-111111?logo=apple&logoColor=white" alt="macOS 26+">
  <img src="https://img.shields.io/badge/Apple%20Silicon-arm64-333333" alt="Apple Silicon arm64">
  <img src="https://img.shields.io/badge/Swift-6.2%20verified-F05138?logo=swift&logoColor=white" alt="Swift 6.2 verified">
</p>

<p align="center">
  <img src="assets/dashboard-preview.svg" width="700" alt="edison 状态面板结构示意图">
</p>

<p align="center"><sub>界面结构示意 · 数据为合成示例 · 原生 SwiftUI · 菜单栏常驻</sub></p>

## 一眼看懂

| 系统状态 | 个人效率 | 本机集成 |
| --- | --- | --- |
| CPU 实时占用与一分钟曲线 | macOS 提醒事项 | AirPods Pro 左耳、右耳与充电盒电量 |
| GPU 利用率、渲染与 Tiler | Codex 剩余额度与重置时间 | YouTu 本地缓存中的剩余流量与到期日 |
| 芯片温度、热状态与开机时长 | 快速新建、查看和完成待办 | 登录后自动启动，不占用 Dock |

## 为什么做成这样

- **只在需要时工作**：面板打开后以每秒一次刷新系统指标；面板关闭时仅保留每 5 秒一次的低频 CPU/GPU 历史采样，进入设置页或 Mac 睡眠时暂停。AirPods、Codex、YouTu 与提醒事项只在面板打开时查询。
- **信息密度刚刚好**：两列玻璃卡片把最常看的信息放在一个 700 pt 宽的面板里，浅色与深色模式均可直接阅读。
- **失败时不闪空白**：Codex、YouTu 与提醒事项的临时读取失败会保留最近一次成功结果，并明确标记数据状态。
- **本机优先**：edison 不包含遥测或自建 HTTP 客户端；系统状态、提醒事项与额度信息均通过本机接口、进程或缓存取得。

应用图标使用 `10` 号球衣作为个人化标识，致敬梅西；菜单栏则使用更适合小尺寸显示的自定义单色标记。点击菜单栏图标打开面板，应用不会出现在 Dock 中。

## 安装

目前仓库不提供经过公证的预构建安装包。请在 **macOS 26 或更高版本的 Apple Silicon Mac** 上从源码构建：

```sh
git clone https://github.com/chenguanrui0112-ui/mac-status-monitor.git
cd mac-status-monitor
./src/edison/Scripts/build-app.sh
```

构建完成后，应用位于 `outputs/edison.app`。将它拖入“应用程序”文件夹，再在 Finder 中右键选择“打开”。脚本生成的是供本机使用的 ad-hoc 签名应用，并非 Apple 公证发行版。

> 当前只针对 **Apple M5 MacBook Air + macOS 26** 完成实机验证，不对其他机型作兼容承诺。数值温度依赖 IOHID 传感器，GPU 与 AirPods 也受硬件和系统版本影响；读取失败时会降级为系统热状态或“暂不可用”。

## 数据与权限

| 功能 | 数据来源 | 何时读取 |
| --- | --- | --- |
| CPU / GPU / 温度 | macOS Mach、IOKit 与系统热状态 | 仅状态面板可见时 |
| AirPods | `pmset` 与蓝牙系统信息 | 面板打开时低频刷新，并短时缓存蓝牙清单 |
| 待办事项 | EventKit / macOS 提醒事项 | 打开面板、新建或完成待办后 |
| Codex 额度 | 本机 Codex App Server | 打开面板或手动刷新时；本机客户端可能联网 |
| YouTu 额度 | YouTu 本地 SQLite 缓存 | 打开面板或手动刷新时 |
| 登录启动 | `SMAppService` | 首次打开面板时尝试注册，之后可在设置中控制 |

第一次连接待办事项时，macOS 会请求“提醒事项”权限；AirPods 状态读取也可能触发蓝牙权限提示。Codex 与 YouTu 卡片需要本机已有对应客户端及可读取的数据；Codex 会复用本机客户端的登录状态。YouTu 的刷新只会重新读取本地缓存，不代表强制联网更新。

## 开发与验证

```sh
# 单元测试
swift test --package-path src/edison

# 编译独立诊断探针
sh src/edison/Scripts/check-probes.sh

# Release 构建
swift build --package-path src/edison --configuration release
```

如果只安装了 Xcode Command Line Tools，且 `xcrun --find xctest` 找不到测试宿主，可改用：

```sh
sh src/edison/Tests/Support/swift-test-clt.sh
```

Tag 校验工作流会检查版本元数据、运行测试、编译诊断探针并执行 Release 构建；它不会自动发布应用或上传构建产物。

## 项目结构

```text
.
├── assets/                  # README 展示素材
├── docs/                    # 需求、架构与开发环境记录
├── src/edison/
│   ├── Sources/EdisonApp/   # SwiftUI 应用与数据提供器
│   ├── Tests/               # 解析、生命周期与并发回归测试
│   └── Scripts/             # 构建、图标与诊断脚本
└── .github/workflows/       # Tag / 手动校验工作流
```
