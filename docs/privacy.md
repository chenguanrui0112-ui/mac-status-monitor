# edison 的数据与权限

[返回项目首页](../README.md) · [使用指南](guide.md) · [数据来源](#数据来源) · [本地存储与网络请求](#本地存储与网络请求) · [第三方资源](#第三方资源)

edison 在 Mac 上采集系统指标，不包含遥测。查询天气、工具额度和跨设备应用图标时可能使用网络。下面按功能说明请求内容和触发条件。

## 首次使用

- **通知与登录项**　首次运行时会请求通知权限，用于久坐提醒。首次打开菜单栏面板时会尝试注册登录项，可在齿轮设置里关闭。
- **提醒事项与蓝牙**　连接待办时会请求提醒事项权限，以便查看、新建或完成任务。查看 AirPods 状态可能触发蓝牙权限提示。
- **天气**　自动模式使用经过取整的近似坐标。也可以拒绝定位，点击卡片上的地名，手动选择城市。
- **屏幕使用时间**　此卡片从本机受保护的 Biome 记录汇总使用时长，需授予完全磁盘访问权限。该权限允许应用读取的内容远超使用时间统计所需。其他卡片无需此权限。iPhone 数据还依赖 Apple 设备之间的同步，可能存在延迟，统计口径也可能与系统不同。[查看配置与统计方式](guide.md#配置跨设备使用时间)。
- **跨设备应用图标**　默认会向 Apple 查询部分缺失的图标。可在使用时间卡片的设备菜单中关闭「自动获取 App Store 图标」。此开关不影响时长统计。

## 数据来源

| 功能 | 数据来源 | 何时读取 |
| --- | --- | --- |
| CPU / GPU / 内存 / 温度 | macOS Mach、IOKit 与系统热状态 | 面板或资源组件可见时每秒刷新，其余时间每 5 秒采样，睡眠期间暂停 |
| Mac 电池与功耗 | 本机 IOKit 电池、电池组和 AppleSMC 整机功耗传感器 | 每 5 秒采样，插拔电源和唤醒时刷新，睡眠期间暂停 |
| 高耗能应用 | 通过本机 `ps` 读取当前用户进程的 CPU 占用，归并辅助进程 | 仅电池详情可见时每 10 秒查询，显示占用至少 5% 的前三个应用 |
| App 内存占用 | NSWorkspace 与当前用户进程的物理内存占用（phys_footprint） | 仅在资源详情列表可见时每 5 秒刷新，确认期间暂停 |
| AirPods | `pmset` 与蓝牙系统信息 | 面板或电池组件显示时查询，配件电源状态变化时刷新，每 30 秒补查一次 |
| 待办事项 | EventKit / macOS 提醒事项 | 打开面板、新建或完成待办后，待办组件可见时每分钟同步 |
| Codex 额度 | 本机 Codex App Server | 打开面板、显示额度组件或手动刷新时，本机客户端可能联网 |
| Codex Token 历史 | 本机 [Codex App Server](https://learn.chatgpt.com/docs/app-server#7-token-usage-chatgpt) 的 `account/usage/read` 返回的账号汇总和每日用量 | 打开 Codex 详情或手动刷新时，客户端可能联网 |
| Gemini 额度 | 本机 Antigravity CLI 的 `agy usage --json` | 打开面板、显示额度组件、检测到新客户端或手动刷新时，CLI 可能联网 |
| Gemini Token 历史 | 本机 Antigravity CLI 的 Gemini 调用元数据，含缓存读写 | 打开 Gemini 详情或手动刷新时，只读本机数据库 |
| YouTu 额度 | YouTu 本地订阅地址的服务器响应 | 打开面板、显示额度组件或手动刷新时 |
| 天气 | [Open-Meteo 天气](https://open-meteo.com/en/docs)与[地名搜索](https://open-meteo.com/en/docs/geocoding-api) | 可见时约每 15 分钟更新天气。自动模式约每 30 分钟或点刷新时获取一次位置，按 0.01° 取整后用于系统地名查询和预报。自动定位结果只在内存中保留。手选城市无需定位权限，提交搜索时发送地名，选择后保存地点和预报。离线时最多保留六小时的天气并标记刷新失败 |
| 屏幕使用时间 | 本机 `~/Library/Biome/streams/restricted/App.InFocus/` 和 `~/Library/Biome/sync/sync.db` 中的设备类型 | 卡片可见时约每五分钟重新汇总，按需手动刷新。使用时长与应用排名只在内存中处理，偏好设置保存设备选项和图标查询开关 |
| 使用时间中的应用图标 | Mac 应用、本机 iPhone 镜像缓存、[Apple 查询接口](https://performance-partners.apple.com/search-api)与 Apple 图像服务器 | 仅查询前四名里本机缺少图标、且有跨设备使用记录的第三方应用。向 Apple 发送按字母排序的应用标识和商店地区，不发送时长、排名或设备名称。先查当前地区，缺失时尝试中国大陆和美国商店。按完整标识匹配，获取的名称、图标、商店信息与查询时间在本机缓存最多 64 项，七天后尝试更新，离线最多沿用三十天。选择「这台 Mac」或关闭自动获取后不发起图标查询 |
| 桌面小组件 | 前台应用、窗口层级和位置、鼠标点击位置、本机偏好设置 | 本机保存组件选择、外观、开关、锁定状态及位置。自动判断只在卡片可见时运行，不采集屏幕图像，不保存点击记录 |
| 侧边栏 | AppKit 鼠标事件、系统快捷键注册 | 启用时根据指针位置和鼠标按键状态判断是否展开，不保存鼠标轨迹。关闭侧边栏时取消事件监听和快捷键注册 |
| 登录启动 | `SMAppService` | 首次打开菜单栏面板时尝试注册，之后可在设置中控制 |
| 久坐提醒 | 运行计时器、屏保、锁屏、显示器与睡眠事件、本机通知 | 连续活动 45 分钟后提醒，锁屏或睡眠期间重置并暂停 |

## 本地存储与网络请求

### 额度与 Token 记录

Codex 和 Gemini 会复用本机客户端的登录状态。查询 Gemini 额度时，edison 只检查登录文件是否存在，由客户端查询额度，不向模型发送提示词。YouTu 会使用本地订阅地址联网查询。对于这三项服务，edison 的本机偏好设置只缓存额度和时间等展示数据，不写入登录凭据或订阅地址。切换账号或订阅后，新数据返回前显示的仍是上次的读数。

Token 历史只在详情页内临时保留，关闭后释放。Gemini 数据只覆盖本机 Antigravity CLI，可能包含多个本地登录过的账号，不含网页和 IDE。edison 仅读取 `~/.gemini/antigravity-cli/conversations/*.db` 的 `steps.metadata` 与 `gen_metadata.data`，按响应 ID 去重，按本机日期汇总输入、输出及缓存读写。推理已包含在输出中。程序不查询对话正文或登录凭据。CLI 的[本地元数据格式](https://docs.rs/reckon-readers/latest/reckon_readers/agy/index.html)可能变化，无法识别或尚未写入主库的记录可能缺失。

### 电池读数和历史

接电时，系统功耗按适配器实际输入减去电池净充电功率估算。使用电池时优先读 AppleSMC 的 PSTR 整机功耗。若该传感器不可用，改用已确认无外部输入的系统负载、放电功率或放电电流与电压估算。刚拔电时电流可能仍为零，暂时没有有效功耗时会显示“测量中”。接电但没有充放电时，净电流可能为 0 A。电池健康按满充容量除以设计容量计算，可能高于 100%，与系统设置的数值可能有差异。充电提示根据当前读数推测。高耗能应用按 CPU 占用排序，百分比在多核上可超过 100%。

电池历史保存在 `~/Library/Application Support/edison/Battery/history.json`。首次使用会从本机已有的 `BatteryBar/history.json` 读取有效记录，原文件保持不变。最近一小时保留完整采样，一小时至一天保留每分钟一个读数，更早的记录每五分钟保留一个，最长保存七天。

“立即充满电”使用系统的私有 PowerUI 接口。不同系统版本上的可用性可能变化。应用不会定时或在下次接电时自动请求充满。

## 第三方资源

天气数据与地名信息由 [Open-Meteo](https://open-meteo.com/en/licence) 和 GeoNames 提供，按 [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) 使用。edison 将天气代码转换为中文描述和系统图标，温度四舍五入为整数。

电池监测与图标改编自 [BatteryBar](https://github.com/isolson/BatteryBar)，[MIT 许可](../src/edison/Sources/EdisonApp/Resources/BatteryBar-LICENSE.txt) 随应用打包。

AI 额度面板参考 [Codenotch](https://github.com/vinzdg/codenotch) 的设计，OpenAI 与 Gemini 图标由其 [GlyphOutline.swift](https://github.com/vinzdg/codenotch/blob/main/Sources/Providers/GlyphOutline.swift) 中的轮廓转换为 SVG。[MIT 许可](../src/edison/Sources/EdisonApp/Resources/Codenotch-LICENSE.txt) 随应用打包。
