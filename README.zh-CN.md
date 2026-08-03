# shelfhand

把新下载的影视资源自动识别、按 Plex 规范命名并归位。**专门为中文影视库设计** —— 文件名再乱也能认，命名后你自己还看得懂。

Windows / Linux / macOS · 四种界面（桌面 GUI、网页、终端 TUI、命令行）· 除可选的终端 UI 库外零第三方依赖。

![网页界面](docs/screenshot-web.jpg)

## 它解决什么问题

Plex 在文件名混乱或标题非英文时匹配得很差。两个真实例子：

- `Fate SF` 文件夹里是 `1b.mp4 … 13b.mp4` —— 既没有可识别的集数模式，文件夹名也不是真实剧名。Plex 两头都抓不到，**整个文件夹被静默跳过**。
- `霸王别姬.mkv` 没有年份 —— Plex 只能拿中文标题去 TMDB 模糊搜索，很容易匹配到错的条目。

解法用的是 Plex 官方支持的**显式 ID 提示**。一个这样命名的文件夹：

```
霸王别姬 Farewell My Concubine (1993) {tmdb-10997}
```

Plex 会直接按 ID 拉元数据，**不再依赖标题文字去搜索** —— 所以前面可读的部分可以是任何东西，包括你自己习惯的中文叫法。这个工具就是帮你生成这种布局。

配合把 Plex 库的元数据语言设为中文，效果是：资源管理器里你看到自己认得的中文，Plex App 里显示完整中文标题和简介，匹配准确率靠 ID 兜底。

## 两个非显然的设计决定

这是本项目真正的价值所在，也是自己写类似工具最容易踩的坑：

### 1. 年份绝不作为 TMDB 搜索的过滤条件，只作排序参考

发布文件名里的年份经常和 TMDB 的主发行年不一致（抢先版、地区发行、流媒体日期）。

真实案例：`Obsession 2025 1080p MA WEB-DL ...mkv` 的正确条目是 `tmdb-1339713`，而它在 TMDB 上的发行日期是 **2026-05-15**。一旦传 `primary_release_year=2025`，**正确答案直接被排除**，剩下 8 个全是错的 —— 而且因为还有结果，「零结果才退回不带年份重搜」的兜底也没触发，最后把排第 13 的错条目当成了首选。

不带年份搜时，正确答案在 TMDB 相关度里**排第 1**。

### 2. 不要按「标题字面相等」重排候选

日本动画在 TMDB 上是「中文本地化名 + 日文原名」，罗马音搜索词跟两者都不字面相等。

真实案例：搜 tv `Cowboy Bebop`，2021 真人版的英文名正好字面相等，于是被「同名优先」的重排顶到第一位，把 1998 动画挤下去了。**TMDB 自己的相关度排序在两个翻车案例里都是对的。**

现在改用**热度落差**识别撞名：1998 动画 1982 票 / 热度 23.6，2021 真人版 482 票 / 热度 7.3 —— 首选不是最热的那个且差距超过 2 倍时，改选热门的并标为「需人工确认」。

## 界面

| 界面 | Windows | Linux | macOS | 说明 |
|---|---|---|---|---|
| `intake-web.ps1` 网页 | ✅ | ✅ | ✅ | 海报大图、简介、点击配置。NAS 上可从别的机器/手机浏览器访问 |
| `intake-gui.ps1` WinForms | ✅ | — | — | 原生桌面窗口 |
| `intake-tui.ps1` Terminal.Gui | 仅 PS7 | ✅ | ✅ | 全屏终端界面，SSH 友好。需先跑 `assets/get-terminal-gui.ps1` |
| `intake-cli.ps1` 菜单 CLI | ✅ | ✅ | ✅ | 零依赖；也支持非交互参数做无人值守 |

四个都是薄壳，业务逻辑全在 `src/intake-core.ps1` 里，那个文件不碰任何界面。

## 环境要求

- **Windows** —— 系统自带的 PowerShell 5.1 就够，零安装。PowerShell 7 也可以。
- **Linux / macOS** —— 需要 PowerShell 7+。
  ```bash
  # Ubuntu/Debian（免 root 的做法：解压到用户目录）
  TAG=$(curl -fsSL https://api.github.com/repos/PowerShell/PowerShell/releases/latest | sed -n 's/.*"tag_name": *"\([^"]*\)".*/\1/p' | head -1)
  curl -fsSL "https://github.com/PowerShell/PowerShell/releases/download/${TAG}/powershell-${TAG#v}-linux-x64.tar.gz" -o /tmp/pwsh.tar.gz
  mkdir -p ~/.local/pwsh && tar -xzf /tmp/pwsh.tar.gz -C ~/.local/pwsh && chmod +x ~/.local/pwsh/pwsh
  ln -sf ~/.local/pwsh/pwsh ~/.local/bin/pwsh
  ```
- 一个免费的 **TMDB API key**。

## 下载

[Releases](https://github.com/Notes-Hub-Sharing/shelfhand/releases) 里每个平台有两种形态，按你想怎么用挑一个。

**要省事 —— 单文件**

| 文件 | 平台 | 怎么用 |
|---|---|---|
| `shelfhand-<版本>.exe` | Windows | 双击 = 图形界面。`--web` / `--cli` / `--tui` 换界面，`--help` 看全部参数 |
| `shelfhand-<版本>.sh` | Linux / macOS | `chmod +x` 后运行，默认网页界面。`--cli` / `--tui` / `--help` 同上 |

**要透明 —— 源码包**

| 文件 | 平台 | 内容 |
|---|---|---|
| `shelfhand-<版本>-windows.zip` | Windows | 完整源码 + `start-*.vbs` / `start-*.cmd`（CRLF 行尾）+ `tests/` |
| `shelfhand-<版本>-linux-macos.tar.gz` | Linux / macOS | 完整源码 + `start-*.sh`（LF 行尾，**已带执行位**，解压就能 `./start-web.sh`）+ `tests/` |

两个源码包除启动器外一字不差。校验：

```bash
sha256sum -c SHA256SUMS.txt                                   # Linux / macOS
Get-FileHash shelfhand-0.1.0-windows.zip -Algorithm SHA256    # Windows
```

### 单文件版到底是什么

**它不是编译出来的原生程序。** PowerShell 脚本做不到那件事 —— 真正的独立二进制要把整个 .NET 运行时打进去（100 MB+），对脚本项目不合理。

单文件版是**自解压壳**：内部附着一份完整源码，首次运行解到缓存目录（Windows `%LOCALAPPDATA%\shelfhand\app\<版本>\`，其它平台 `${XDG_CACHE_HOME:-~/.cache}/shelfhand/`），之后直接拉起里面的脚本。第二次运行不再解压。

内含的源码随时可以原样取出，这也是 GPL 要求的：

```
shelfhand-0.1.0.exe --extract          # Windows
./shelfhand-0.1.0.sh --extract         # Linux / macOS
```

**两个真实代价，选之前知道：**

- **未签名的 `.exe` 会触发 SmartScreen**（「Windows 已保护你的电脑」，要点「更多信息 → 仍要运行」）。杀软对自解压壳的启发式误报也比普通 zip 常见。源码 zip 没有这个问题。
- 单文件版**不含 `tests/`**（那是「拿来就用」这条路，不需要自查工具）。想跑测试自证请下源码包。

依赖没变：Windows 用系统自带的 PowerShell 5.1（零安装），Linux / macOS 需要 PowerShell 7，终端图形界面额外要 PS7。

### 或者直接克隆

纯脚本项目，没有编译步骤，克隆和源码包等价（源码包只是少了几个开发用文件）。

自己出包：`pwsh ./build-release.ps1`，四个产物落在 `dist/`。只要源码包不要单文件：加 `-NoSingleFile`。

## 快速开始

```bash
git clone https://github.com/Notes-Hub-Sharing/shelfhand
cd shelfhand
```

然后**双击根目录里的启动器**就行，不用记命令、不用右键「用 PowerShell 运行」：

| 双击这个 | 起哪个界面 | 有终端窗口吗 |
|---|---|---|
| `start-web.vbs` | 网页界面 | 没有 |
| `start-gui.vbs` | 图形界面 WinForms | 没有 |
| `start-tui.cmd` | 终端图形界面 | 有（它本身就是终端界面） |
| `start-cli.cmd` | 命令行界面 | 有 |
| `./start-web.sh` `./start-tui.sh` `./start-cli.sh` | Linux / macOS 对应界面 | 按界面而定 |

启动器**靠自身所在位置推导仓库路径**，所以仓库放哪、搬到哪都不用改。

也可以照旧直接跑脚本：

```bash
# Windows
powershell -ExecutionPolicy Bypass -File src/intake-web.ps1
# Linux / macOS
pwsh src/intake-web.ps1
```

浏览器会打开 `http://127.0.0.1:8770/`。**首次运行会直接落在「设置」页** —— 选媒体库根目录、粘 TMDB key、保存。不需要手改任何配置文件。

之后的日常流程：

1. 下载好的东西丢进 `<媒体库根>/_入库/` 对应子目录
2. 点「扫描投放区」
3. 核对：高置信自动勾选；可疑的标黄、不勾选、说明里写清原因
4. 点「执行入库」
5. 去「修匹配」跑一次（见下方说明）

## 快捷方式（可选）

想固定到开始菜单或放到桌面，跑一次：

```bash
powershell -ExecutionPolicy Bypass -File setup.ps1   # Windows
pwsh ./setup.ps1                                     # Linux / macOS
```

`setup.ps1` 是**可选的** —— 上面的启动器不跑它也能用。它只做四件事：报告本机哪些界面能用、检查启动器是否齐全、提示还没配置、最后问一次要不要建快捷方式。

**快捷方式默认一个都不建。** 最后那一步会列出「界面 × 位置」的所有组合逐个编号，你输哪个就只建哪个，直接回车就什么都不建：

```
       位置 = 开始菜单                位置 = 桌面
   [1] 网页界面                   [5] 网页界面
   [2] 图形界面 WinForms          [6] 图形界面 WinForms
       终端图形界面 TUI（不可用：缺 PowerShell 7）
   [4] 命令行界面 CLI             [8] 命令行界面 CLI
```

非交互用法：

```bash
pwsh ./setup.ps1 -Shortcuts web:start,gui:desktop   # 指定要哪几个
pwsh ./setup.ps1 -Shortcuts none                    # 只做检查，不建
pwsh ./setup.ps1 -Uninstall                         # 删掉本程序建过的（只删自己建的）
pwsh ./setup.ps1 -NoWsh                             # WSH 被组策略禁用时的替代启动器
```

四个界面各有自己的图标（进度条颜色 + 右上小角标区分），在开始菜单里一眼能分清是哪个。

> **一个已知取舍**：`.vbs` / `.cmd` / `.sh` 这些脚本文件**没法内嵌图标**，双击文件本身显示的是系统脚本图标。自制图标只在 `setup.ps1` 建出来的快捷方式上生效。

## TMDB API key

免费申请：<https://www.themoviedb.org/settings/api>。填到「设置」页，或直接写入 `<配置目录>/tmdb.key`。

**每个使用者必须用自己的 key，仓库里不会附带** —— TMDB 条款不允许分发 key。

为什么用 API 而不是爬网页：API 带 `language=zh-CN` 时会在同一条结果里同时返回中文标题和官方原名，正好就是命名规范需要的两个字段。

## 命名规范

```
剧集：<库>/中文名 官方原名 (年份) {tmdb-ID}/Season 01/中文短名 - S01E01.mkv
电影：电影/<分类>/中文名 官方原名 (年份) {tmdb-ID}/同名.mkv
```

三条 Plex 硬要求（不能本地化）：季文件夹必须是英文 `Season NN`（特典用 `Season 00`）；剧集文件名必须含 `SxxExx`；标题+年份+ID 只写在剧集根文件夹上。

花絮目录只认这些英文名：`Featurettes` / `Other` / `Behind The Scenes` / `Deleted Scenes` / `Interviews` / `Scenes` / `Shorts` / `Trailers`。

## 投放区可以怎么放

剧集库（动画 / 剧）下面两种放法都认：

```
_入库/动画/<剧名文件夹>/ep01.mkv ...     一部剧一个文件夹
_入库/动画/<剧名文件夹>/Season 01/...    带季目录也行
_入库/动画/某剧 - 04.mkv                 直接平铺，不建文件夹
```

平铺的文件按「从文件名推断出的剧名」分组，同一部剧的多个文件只查一次 TMDB。推断时会先剥掉集号标记（`- 04`、`[04]`、`E04`、`第04话`、`S02E03`）和压制组标签。名字本身带数字的剧不会被误伤 —— `Gundam 00 - 01.mkv` 推出来是 `Gundam 00` 而不是 `Gundam`。

电影库一直是递归扫的，平铺或放子目录都行。

> 凡是投放区里既没进计划、也没有对应跳过说明的视频文件，扫描结束时都会被单独列出来并说明原因。**不会出现「扫描完说没有新内容、但文件还在那儿」这种情况。**

## 自动处理的几件事

- **给在追的番补新集**：库里已有同一部作品的文件夹时，沿用现成的文件夹名和现成的文件命名风格，不会另建一个。（TMDB 原名是日文，直接用会生成 `地狱乐 地獄楽 (2023) {tmdb-117465}`，和你手工建的 `地狱乐 Hell's Paradise (2023) {tmdb-117465}` 并存。）
- **认 tvdb / imdb 命名的目录**：Plex 的 ID 提示支持 `{tmdb-}` `{tvdb-}` `{imdb-tt}` 三种，而本工具搜的是 TMDB。库里是 `{tvdb-450475}` 这种目录时，会用 TMDB 的 `/find` 接口把外部 ID 桥接成 tmdb ID 再比对，因此照样能认出是同一部、把新集补进去，**不需要你去改目录名**。只在按 `{tmdb-}` 没命中时才发这个请求，正常情况零额外开销。
- **跨季连续编号**：发布方按 01–26 连续编号、但 TMDB 上是两季各 13 集时，自动拆成 `Season 01` / `Season 02`。
- **集号识别**：`S01E02`、`第03集`、`EP04`、`[05]`、`- 06 `、`FLCL 04 Full Swing`（数字夹在中间）、纯数字。识别前先剥掉 `1080p`/`x265`/`FLAC`/`BDRip`/`1920x1080` 这类噪音，否则 `720`、`H.264` 里的数字会被当成集号。
- **电影标题按年份切分**：年份之前的就是片名。只靠剥噪音的话 `Obsession 2025 1080p MA WEB-DL DDP5 1 Atmos H 264-BYNDR` 会被拼成 “Obsession MA 1 -BYNDR”。多个年份时取最后一个，所以 `Blade Runner 2049 2017 1080p` 能正确用 2017 作年份。
- **字幕**：同名 `.ass/.srt/.ssa/.sup` 跟随主视频改名，并按 `sc/chs/简` → `.zh-Hans`、`tc/cht/繁` → `.zh-Hant` 补语言标签。
- **全角冒号 `：`** 替换成空格 —— 经 SMB 共享到部分电视客户端会出问题。

## 置信度规则

高置信度会自动勾选，其余留置等人工确认。判定条件：

- TMDB 只返回 1 个候选
- 有年份提示时：「同名 **且** 年份差 ≤ 1 年」的候选恰好 1 个
- 没有年份提示时（剧集文件夹常见）：信 TMDB 首选，但有两道防撞名 ——
  - 除首选外还有别的候选与搜索词字面同名（重制版/真人版）→ 留置
  - 有别的候选热度高出 2 倍以上 → 改选那个并留置

其余一律留置。常见留置原因：同名片太多（「Obsession」12 个候选里 2 个同名且年份接近）、集号超出该季集数。

### 高置信也允许你自己改

自动勾选**不等于**锁死。任何一行都能改，包括高置信的：

- **换候选** —— 候选列表在任何置信度下都可用，看海报和简介判断
- **粘 TMDB 链接或 ID** —— 一锤定音
- **输关键词重新搜索** —— 同一个输入框，填的不是链接/ID 就当搜索词，把候选列表整个换掉
- **直接改目标路径**
- **在投放区把名字改成 `随便什么 {tmdb-60874}`** —— 下次扫描直接用这个 ID，跳过搜索

第三条是给「候选列表只有一项」的那两类行准备的 —— **TMDB 唯一结果**和**名字里已经写了 ID**：它们都是高置信，但没有别的候选可选，只能靠重搜换掉。

改选后置信度提为「高」、说明写成「人工确认」或「手动指定」，并自动勾上；同一部作品的所有文件（含跟随的字幕）一起改。

## 「修匹配」为什么必要

有些 Plex 服务器扫描完**不会把元数据落库** —— 条目挂在 `tv.plex.agents.none` 上，表现为有文件但没封面没简介。日志里剧集的 `Agent Match stage` 是 `0.00 sec`（根本没发网络请求），而电影是 `0.20 sec` 正常命中。

「修匹配」列出这些条目并调 Plex API 强制匹配。**每次新增后建议都跑一次。**

## 安全机制

- **两段式**：先建计划 → 你核对 → 才执行。确认前什么都不动。
- **执行前校验**，任一不过则整批中止、不做任何改动：源文件存在 / 目标路径唯一 / 目标不存在 / 路径长度（Windows 260） / 目标必须在媒体库根目录内。
- **只做移动**，从不复制、从不删除源文件。同盘移动是瞬时的。
- **每次执行生成撤销脚本**，逆序还原全部移动。
- **不碰未完成的下载**：扩展名黑名单（`.pptd .part .!qb .crdownload …`）+ 独占打开探测 + 体积稳定性采样。

⚠ **Linux/macOS 上有功能降级**：「独占打开」这道检测在那些系统上**无效** —— 它们默认不做强制文件锁，正在被写入的文件照样能独占打开成功。只剩黑名单和体积采样两道（采样间隔默认 3000ms 而非 Windows 的 1200ms）。**Linux 上请等下载完全结束再扫描。**

## 配置

配置、私钥、撤销脚本都存在系统用户目录下，**刻意不放在媒体库里** —— 媒体库保持干净，也从根上避免私钥被误提交进仓库。

| 平台 | 位置 |
|---|---|
| Windows | `%LOCALAPPDATA%\shelfhand\` |
| Linux / macOS | `${XDG_CONFIG_HOME:-~/.config}/shelfhand/` |

可用环境变量 `SHELFHAND_CONFIG` 指定别的配置文件路径（测试就是这么隔离的）。字段见 `config.example.json`：

- `MediaRoot` 媒体库根目录
- `Libraries` 三个库的文件夹名（`anime` / `tv` / `movie`）
- `MovieCategories` 电影分类子目录；**留空数组＝不分类**，电影直接落在电影库根下
- `InboxName` 投放区文件夹名
- `PlexBaseUrl` / `PlexPrefsPath`（后者仅 Linux/macOS 需要）
- `VideoExtensions` / `SubtitleExtensions` / `IncompleteExtensions`
- `StabilitySampleMs` 体积采样间隔，0＝用平台默认

Plex token 从不落盘：Windows 读注册表 `HKCU:\Software\Plex, Inc.\Plex Media Server`，Linux/macOS 读 `Preferences.xml` 的 `PlexOnlineToken`。

## 非交互用法

```bash
pwsh src/intake-cli.ps1 -Scan               # 只扫描并打印计划
pwsh src/intake-cli.ps1 -Execute -Yes       # 扫描后直接执行已勾选项
pwsh src/intake-cli.ps1 -FixMatch -Yes      # 强制匹配 Plex 未匹配条目
pwsh src/intake-cli.ps1 -Undo <文件名>       # 执行指定撤销脚本
pwsh src/intake-cli.ps1 -About              # 许可证与数据来源
```

### 网页界面的进程生命周期

```bash
pwsh src/intake-web.ps1 -Port 9000
pwsh src/intake-web.ps1 -Bind 0.0.0.0 -NoBrowser -Persist   # NAS 上常驻
```

**默认「关掉网页 → 服务自己退出」。** 页面每 10 秒发一次心跳，关标签页时用 `sendBeacon` 发一次告别；服务端在没有活跃页面并过了宽限期（约 15 秒）后停止。这样双击图标启动的隐藏进程不会一直挂在后台。F5 刷新不会误杀 —— 宽限期就是为它留的。

- **`-Persist`** 关掉全部自动退出，供 NAS / systemd 常驻。`-Bind 0.0.0.0` 的场景基本都该配上。
- **重复启动无害**：端口已被占用时会先探测占用者是不是本程序，是的话直接把浏览器指到已有实例然后退出。所以「图标点两下」只会开一个进程。
- 没有任何页面连上来时，最多等 120 秒也会退出，免得留下永久隐藏进程。

⚠ `-Bind 0.0.0.0` 会监听所有网卡，而**本程序没有任何认证机制**。只在可信网络里这么用。

## 开发

```
start-*.vbs / *.cmd   Windows 双击启动器（路径无关，随仓库提交）
start-*.sh            Linux / macOS 双击启动器
setup.ps1             可选：环境检查 + 建快捷方式
src/intake-core.ps1   引擎 + 平台适配层（唯一含业务逻辑的文件）
src/intake-gui.ps1    WinForms 薄壳
src/intake-web.ps1    自实现最小 HTTP 服务 + 静态资源
src/intake-tui.ps1    Terminal.Gui 薄壳
src/intake-cli.ps1    终端薄壳
web/                  网页前端（原生 HTML/CSS/JS，无构建步骤）
tests/                测试，run-all.ps1 按平台跳过不适用项
assets/               图标（5 个变体）+ Terminal.Gui 依赖获取脚本
```

```bash
pwsh tests/run-all.ps1
```

Windows 248 条断言。**引擎类测试对 TMDB 打桩，不需要 API key**，贡献者可以直接跑。`test-web-lifecycle` 要起真实的 HTTP 服务，约 90 秒。

「套用候选」这类会改计划的逻辑一律在 `intake-core.ps1` 里（`Set-PlanCandidate` / `Resolve-CandidateInput` / `Merge-RowCandidates`），四个界面只负责取用户输入和刷界面 —— 以前四份各写一遍，已经漂移过（有一份重建候选时丢了 `kind`/`overview`/`url`）。

### 改代码时的几个坑（都是实际踩过的）

- `.ps1` 必须存成**带 BOM 的 UTF-8** —— Windows PowerShell 5.1 会把无 BOM 的文件按 GBK 读，中文全乱码并报语法错。
- 因此**这些 `.ps1` 不能加 shebang**：BOM 会挡在 `#!` 前面，Linux 内核就认不出来了。`.sh` 启动器显式调 `pwsh`，正是为了绕开这一点。
- **`.cmd` / `.vbs` 必须是 CRLF**，`.sh` 必须是 LF。`.gitattributes` 里全局是 `eol=lf`，所以那两类单独覆盖了。
- **`@($null).Count` 是 1，不是 0。** 所以 `if (@($x.all).Count -eq 0) { ...兜底... }` 是**死代码** —— 五个前端都这么写过，结果缺失的候选列表退化成「一个字段全空的候选项」，按「套用」还会把 `$null` 送进改名逻辑生成垃圾目录名。判内容：`if (-not $all -or -not $all[0])`。
- **`-WindowStyle Hidden` 在 Windows 11 上藏不住控制台。** 默认终端交给 Windows Terminal 之后，PowerShell 隐藏的是 OpenConsole 的傀儡窗口，真正可见的 WT 窗口不受影响。要彻底不分配控制台，只能用 GUI 子系统的宿主启动（本项目用 `.vbs` + `wscript.exe`），或者 `conhost.exe --headless`。
- **`wscript` 的 `Run(..., 0, ...)` 会把 SW_HIDE 传给子进程的第一个顶层窗口** —— 控制台藏住了，WinForms 主窗口也一起藏住，进程在跑但屏幕上什么都没有。要在 `Shown` 事件里显式 `WindowState = Normal` + `Visible = $true` + `Activate()` 摆回来。
- **`System.Drawing.Icon` 解不了 PNG 压缩帧的 `.ico`** —— 资源管理器和快捷方式从 Vista 起就认，但 .NET Framework 不认，`DrawIcon` 和 `ToBitmap` 画出来都是彩色噪点。`Form.Icon` 走的正是这条路。所以 `make-icon.ps1` 对 ≤64px 写 DIB 帧、128/256 才用 PNG。
- **双引号里 `` `a `` 是响铃字符(BEL)**，`"$base`api/state"` 会拼出 `.../<BEL>pi/state`。用 `"${base}api/state"`。
- **`TcpListener` 默认不独占端口**（相当于 SO_REUSEADDR），第二个实例能把同一端口再绑上，两个进程各自 accept、请求随机落一个。要显式 `$listener.ExclusiveAddressUse = $true`。
- **命令行界面里中英混排要按显示宽度补齐**，不能用 `-f "{0,-30}"` —— 那是按字符数算的，而中日韩字符占两列。
- 单元素时函数返回值会被拆成裸对象，`(A) + (B)` 会去找 `op_Addition` 然后炸掉。两边都要 `@()`。
- **变量名不能叫 `$script:IsWindows` / `$script:IsMacOS`** —— PS7 里它们是只读自动变量，即便加 `script:` 前缀赋值也会抛 `Cannot overwrite variable ... read-only`。本项目用 `PlatIsWin` / `PlatIsMac`。
- PowerShell 变量名**不区分大小写**，`$M` 和 `$m` 是同一个变量。
- **函数返回空数组会被输出管道拆解成 `$null`**，调用方 `@($null)` 就变成含一个 null 元素的数组。网页 API 因此返回过 `[null]`。解法是返回 hashtable 并在同一作用域内做 `[object[]]` 转换。`Write-Output -NoEnumerate` 不行 —— 会被 `ConvertTo-Json` 序列化成 `{"value":[],"Count":0}`。
- **WinForms 是「后添加的控件先停靠」**，`Dock=Fill` 的必须最先 `Controls.Add`。
- `DataGridView.Columns.AddRange(@(...))` 会失败（`Object[]` 无法转 `DataGridViewColumn[]`），要逐列 `Add`。
- `SplitContainer` 的 `SplitterDistance` / `Panel*MinSize` 必须等控件有真实宽度后再设（放 `Shown` 事件里）。
- **PS 5.1 的 `Invoke-RestMethod` 会把无 charset 的响应按 Latin-1 解码**，Plex 返回的中文标题变乱码。本项目用 `Invoke-PlexJson` 自己读原始字节按 UTF-8 解。
- `Start-Process -WindowStyle` 在 Linux/macOS 版 PowerShell 上不支持。
- 网页前端**刻意不轮询进度**：服务端是单线程的，扫描期间高频轮询会把 accept 队列堆满，真正的请求反而拿不到连接槽（实测卡死 40 秒以上）。想看逐条进度用 CLI 或 WinForms。

## 许可证

GPL-3.0-or-later。Copyright (C) 2026 Notes-Hub-Sharing。详见 [LICENSE](LICENSE)。

Terminal.Gui 与 NStack（按需下载，未随仓库分发）为 MIT 许可，版权归其各自作者。

## 数据来源

**This program uses TMDB and the TMDB APIs but is not endorsed, certified, or otherwise approved by TMDB.**

<a href="https://www.themoviedb.org/"><img src="docs/tmdb-attribution.svg" alt="TMDB" height="20"></a>

影视元数据来自 [TMDB](https://www.themoviedb.org/)。TMDB 未对本程序作出任何形式的认可、认证或批准。使用者需自行申请 TMDB API key。
