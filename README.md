# CornerFan

A **quarter-circle launcher** that lives in the bottom-right corner of your macOS screen.
Push the cursor into the corner and a frosted-glass fan with **four concentric rings (20 slots)** slides out with your apps, folders, files and web shortcuts. Click to open.

![CornerFan](docs/01-fan.png)

<table>
<tr>
<td width="50%"><img src="docs/02-edit-mode.png" alt="Edit mode"><br><sub>Edit mode — the settings ring grows outside the fan</sub></td>
<td width="50%"><img src="docs/03-add-item.png" alt="Add an item"><br><sub>Click an empty slot to add a URL, a file or an app</sub></td>
</tr>
<tr>
<td width="50%"><img src="docs/04-hover-label.png" alt="Hover label"><br><sub>Hover label — the name rides the arc</sub></td>
<td width="50%"></td>
</tr>
</table>

## What it is

macOS already has hot corners, but they only run one app or one Mission Control action, and the system list is not writable by third-party apps. CornerFan fills that gap: **one corner, four rings, twenty slots, everything you actually use**.

It is a single Swift binary with no dependencies. The UI is one HTML file drawn with SVG/CSS inside a `WKWebView`; the AppKit layer handles what a web page cannot — hot-corner detection, Finder drags with real paths, `NSWorkspace` icons, the file panel, and the background windows that keep a website logged in.

## The fan

```
        ┌────────────── outer ring: 8 slots
      ┌────────────── ring 3: 6 slots
    ┌────────────── ring 2: 4 slots
  ┌────────────── ring 1: 2 slots
  └─ corner: + / × button
```

| Ring | Slots | Icon radius | Sector |
|---|---|---|---|
| 1 (innermost) | 2 | 94 px | 45° |
| 2 | 4 | 168 px | 22.5° |
| 3 | 6 | 242 px | 15° |
| 4 (outermost) | **8** | 316 px | 11.25° |

- The fan spans a full **90° quadrant** (`0°…90°`); its two straight edges sit flush with the screen's right and bottom edges.
- Slots are 50 px rounded tiles (13 px corner radius); radial pitch is a constant 74 px.
- The glass plate runs from r=62 (the notch that holds the `+` button) to r=356, with etched ring separators at the midpoints between rings.
- Panel size: 420 px normally, 480 px in edit mode.

## Features

- **Hot-corner trigger** — a 50 ms global mouse poll, so it works on every Space including full screen, and needs **no accessibility permission**.
- **Drag & drop from Finder** — real absolute paths, and real macOS icons from `NSWorkspace` (re-rasterised to 96 px), so a dropped app looks exactly like it does in Finder.
- **Adding is an explicit mode.** Shortcuts can only be added while **edit mode** is on. Dragging an app past the corner does *not* summon the fan; drags are ignored and the drop area is inert outside edit mode.
- **Reorder inside the fan** — in edit mode, drag a filled tile onto another tile to swap them.
- **Drop never silently overwrites** — dropping onto a filled tile puts the new item there and moves the previous one to the first free slot. Only a full fan refuses.
- **Undo** — removing a tile (red `×` or right-click → Remove) shows a toast with **Undo** for 5 seconds.
- **Web shortcuts** — clicking one opens the page in your **default browser**, so it inherits your logins, extensions and tabs. The tile shows the site's **own favicon** (fetched from `https://<host>/favicon.ico`, falling back to `apple-touch-icon.png`, and to the first letter of the host if neither exists).
- **Keep me logged in** (opt-in, per shortcut) — sites that log you out whenever the browser closes (SSO session cookies) can be marked *keep logged in*: CornerFan then hosts that page itself, so clicking the shortcut opens **both** the browser **and** CornerFan's own window, which stays alive in the background holding the login. Right-click a URL tile → **设为保持登录**.
- **Broken paths are visible** — if an app was uninstalled or renamed, its tile gets an orange `!` badge and its tooltip says the original path is gone, instead of failing silently.
- **Arc settings ring** outside the fan with two sliders you drag *along the curvature*:
  - panel opacity (10 %–90 %)
  - auto-hide delay (0–5 s, `0` = hide immediately)
- **Hover label** — the item name appears on an arc outside the fan, hugging the curve, and follows the hovered slot's angle; it stays out of the way while editing.
- **Clipboard / keyboard handling that actually works** — the app reads the real pasteboard, including the private types Chrome and Firefox use (`org.chromium.source-url`, `text/x-moz-url`), so copying a *page* (not just a link) still gives you its URL. `⌘V` `⌘C` `⌘X` `⌘A` `⌘Z` inside the add box are implemented by the app itself — an `LSUIElement` app has no menu bar, so the standard edit actions have nothing to route them.
- **Never in your way** — auto-hides after a configurable delay, and the panel becomes click-through as soon as the cursor leaves the fan's radius, so the desktop behind stays usable.
- **Menu-bar fallback** — a `⌜` status item with show / edit mode / add URL / quit.
- **Auto-start** — `install.sh` registers a LaunchAgent.

## Requirements

- macOS 13 (Ventura) or later
- Swift 5.9+ — install with `xcode-select --install`

## Install

```bash
git clone https://github.com/<your-name>/corner-fan.git
cd corner-fan

./install.sh                 # build → copy to /Applications → register login item → launch
./install.sh --uninstall     # remove the app, the login agent, and stop it
```

Only want the `.app`?

```bash
./build.sh release           # → dist/CornerFan.app
```

> `build.sh` uses SwiftPM first and automatically falls back to `swiftc` when SwiftPM's
> `xcrun --show-sdk-platform-path` lookup fails (fresh Command Line Tools without a
> `Platforms/` folder). The project has no external dependencies, so the result is identical.

The bundle id is `com.example.cornerfan` (it names the login agent and the app's WebKit data folder).
To use your own, change `CFBundleIdentifier` in `Resources/Info.plist` and `BUNDLE_ID` at the top of `install.sh`.

## Usage

| Action | How |
|---|---|
| Show the fan | Move the cursor into the **bottom-right corner** |
| Open an item | Click its tile |
| Hide | Move the cursor away (after the delay), or press `Esc` |
| Enter / leave edit mode | Click the round `+` at the corner gap — it rotates into `×` |
| Add a file or app | **In edit mode**, drag it from Finder onto a tile |
| Reorder | **In edit mode**, drag a filled tile onto another tile — they swap |
| Replace a slot | Drop onto a filled tile: the new item takes the slot, the old one moves to the first free slot |
| Add a web shortcut | **In edit mode**, click an empty tile to open the **Add here** card and type a URL |
| Add from clipboard | Open the card, then click **📋** — a copied URL is placed in the box for you to confirm (a copied *file* is added straight away, since a path cannot be shown in a URL box) |
| Paste a URL / text | Copy it anywhere, then `⌘V` inside the add box |
| Keep a site logged in | Right-click the URL tile → **设为保持登录**. Clicking it then opens the browser *and* CornerFan's own window; log in once in that window and it stays logged in even after the browser quits. Right-click → **关闭它的窗口** ends it |
| Remove an item | In edit mode, click the red `×` on the tile, or right-click → **Remove**. The toast offers **Undo** for 5 seconds |
| Opacity / auto-hide delay | In edit mode, drag the two arc sliders on the ring (grab anywhere on the ring) |
| Menu bar | The `⌜` status item: show · edit mode · add URL · quit |

While a drag is in progress **and edit mode is on**, the hot-corner zone widens from 10 px to 110 px, so you do not have to hit the exact corner to drop something in.

## Browser preview

`demo/corner-fan-demo.html` is the same UI page running in a browser — open it directly, no server needed. Try the arc sliders, edit mode, drag-to-reorder and the add card without building anything.

You can also deep-link into a state, which is handy for screenshots and reviews:

```
demo/corner-fan-demo.html#open      fan open
demo/corner-fan-demo.html#edit      edit mode + settings ring
demo/corner-fan-demo.html#ask       the "Add here" card
demo/corner-fan-demo.html#hover     hover label
```

(The demo dataset is placeholder content; the real app shows your own items.)

## Architecture

```
Sources/CornerFan/main.swift        NSApplication · NSPanel · hot-corner polling · drag & drop wiring ·
                                    arc settings persistence · status-bar menu · activation policy
                                    handling (keyboard input needs .regular on modern macOS)
Sources/CornerFan/Bridge.swift      native → JS message encoding (JSON-safe string literals)
Sources/CornerFan/DragReader.swift  drag payload parsing: Finder files AND browser links
                                    (public.url / text/uri-list / public.utf8-plain-text)
Sources/CornerFan/ResidentWeb.swift off-screen windows that host a "keep me logged in" site and
                                    keep its session cookies alive (rewritten to a 30-day expiry)
Resources/corner-fan-app.html       the UI: SVG glass plate + four rings of tiles, arc settings ring,
                                    arc sliders, textPath labels, favicon lookup, drag reorder, toasts
Resources/Info.plist                LSUIElement = true (no Dock icon), bundle id
build.sh · install.sh               build the .app bundle (SwiftPM, swiftc fallback) / install + agent
demo/corner-fan-demo.html           browser-previewable copy of the UI page
docs/                               screenshots
```

The window is a transparent `NSPanel` hosting a transparent `WKWebView`. Everything visual is a single HTML file with no framework and no build step. Geometry lives in one `480 × 480` coordinate space anchored at the bottom-right corner; the panel is simply a window onto it.

## Privacy

CornerFan is local-only:

- Ordinary web shortcuts are handed to your default browser with `NSWorkspace.open` — the app never loads them.
- To draw a shortcut's icon, the page makes an ordinary HTTPS request to **the site's own host** for `favicon.ico` (then `apple-touch-icon.png`). No third-party favicon service is contacted.
- Shortcuts you mark as **keep logged in** are the exception to "never loads them": the app loads those pages itself, in its own `WKWebView`, so it can hold the session. Those cookies live in CornerFan's own `WKWebsiteDataStore` (on your disk, alongside its other app data), never in your browser's profile. Turn the flag off and the app stops loading that page.
  - On those pages, session cookies (the ones with no expiry — what SSO logins usually set) are rewritten with a 30-day expiry so the login survives a restart. That is a deliberate trade-off: the session outlives the "closed tab" it was designed for. Uncheck the flag if you do not want it.
- Nothing is uploaded, synced or sent anywhere. Settings live in `UserDefaults` (opacity, delay, the list of hosted URLs) and the page's `localStorage` (the shortcuts themselves). Icons are **not** stored — they are re-read from `NSWorkspace` at launch.
- No analytics, no accounts, no telemetry, no auto-update.
- The only file it writes is a debug log at `~/Library/Logs/CornerFan.log` (a handful of lifecycle lines).

## Notes & limitations

- macOS's own **System Settings → Desktop & Dock → Hot Corners** list is private; third-party apps cannot register into it. Global mouse polling is the equivalent, and needs no permission.
- **20 slots** is the ceiling. The outer ring starts at 8 because 6 left it visibly emptier than the ring inside it (arc pitch 83 px vs 63 px); at 8 the two match (62 px vs 63 px). The trade-off: when the fan is completely full, the two end tiles of the outer ring sit only ~6 px from the screen edge.
- Icons are re-fetched on every launch rather than cached on disk, so a tile may show its letter fallback for a moment right after launch.
- Mouse polling runs at 50 ms. It is a tiny amount of work, but it does mean the process is always awake.
- `build.sh` applies **ad-hoc** code signing (`codesign --sign -`). Anyone building from source gets a locally-signed app; distributing a notarised build requires your own Developer ID.
- Keyboard input inside the panel needs the app to be activated, which requires briefly switching its activation policy from `.accessory` to `.regular`. That is the only reason you may see a Dock icon flash for a moment after typing a URL.
- The UI text is currently **Chinese only**. English strings would be a welcome PR.

## Contributing

Issues and pull requests are welcome. Useful things to know:

- The UI is a single file — `Resources/corner-fan-app.html`. Open `demo/corner-fan-demo.html` in a browser while editing it; no rebuild needed for UI changes.
- Keep the design tokens at the top of the file the single source of truth for colours and radii; avoid hard-coded values.
- After changing the geometry, check every hard-coded radius in `main.swift` (`visibleRadius` for click-through, the panel sizes) — the UI's radii and the window's thresholds must agree or controls become "visible but not clickable".
- `Tests/DragReaderTest/main.swift` is a dependency-free assertion suite for the drag/clipboard parser. It synthesises the real pasteboard shapes Chrome, Safari, Firefox and Finder produce, plus the negative cases (`mailto:`, `javascript:`, bare file names, …). Run it with:
  ```bash
  swiftc -O Sources/CornerFan/DragReader.swift Tests/DragReaderTest/main.swift -o /tmp/dragtest && /tmp/dragtest
  ```
  If you touch parsing, add a case for the shape that broke — every assertion in there came from a real bug.

## License

[MIT](LICENSE)

---

## 中文说明

**CornerFan** 是常驻 macOS **右下角触发角**的扇形启动器：鼠标推到屏幕右下角，一块毛玻璃扇面滑出来，里面是 **四层同心环、共 20 个格子**，放你的 App、文件夹、文件和网址，单击即打开。

![CornerFan](docs/01-fan.png)

**扇面几何**

| 层 | 格数 | 图标半径 | 扇区角 |
|---|---|---|---|
| 第 1 层（内） | 2 | 94 px | 45° |
| 第 2 层 | 4 | 168 px | 22.5° |
| 第 3 层 | 6 | 242 px | 15° |
| 第 4 层（外） | **8** | 316 px | 11.25° |

- 扇面占**完整 90° 象限**（0°–90°），两条直边与屏幕右边缘、下边缘齐平
- 格子 50 px 圆角方块（圆角 13），径向间距统一 74 px
- 玻璃底板 62–356（62 是给角落 `+` 按钮留的缺口），环带分隔弧落在相邻两层的径向中点
- 面板尺寸：常态 420、编辑态 480

**功能**

- **热角呼出**：50ms 全局鼠标轮询，全部 Space（含全屏）生效，**不需要辅助功能权限**
- **从访达拖拽添加**：记录真实绝对路径，图标取自 `NSWorkspace`（统一重绘到 96px）
- **添加是显式模式**：只有进入编辑模式才能往格子里放东西。平时拖着 App 经过角落**不会**叫出扇面，落点也不接收
- **扇面内重排**：编辑态把已填格子拖到另一个格子上即**交换**
- **不静默覆盖**：拖到已占用的格子 → 新条目占位、原条目挪到第一个空位；整盘满了才拒绝
- **可撤销**：删除（红 `×` 或右键移除）后 toast 里给 5 秒「撤销」
- **网址快捷方式**：点击用**系统默认浏览器**打开，登录态/扩展/标签页全部沿用。格子上显示**站点自己的 favicon**（`https://<host>/favicon.ico`，失败再试 `apple-touch-icon.png`，都没有才退回域名首字母）
- **保持登录**（按条目可选）：一关浏览器就退登的站点（SSO 会话 cookie），标记后由 CornerFan 自己承载：点击时**浏览器和 CornerFan 的窗口一起开**，后者留在后台把登录态拿住。右键网址条目 →「设为保持登录」
- **失效路径看得见**：App 被卸载/改名后，格子会亮橙色「!」角标，悬停提示"原路径已失效"，不会静默变成字母块
- **弧形设置环**：扇面外一圈，两条沿弧度拖的滑块 —— 面板不透明度（10%–90%）、离开后的收起延时（0–5 秒）
- **悬停名称**：沿弧贴在扇面外侧，跟着被悬停格子的角度走，编辑时不打扰
- **剪贴板与键盘**：兼容 Chrome / Firefox 的私有剪贴板类型（`org.chromium.source-url`、`text/x-moz-url`）——在 Chrome 里**复制整个网页**也能取到地址；输入卡片里的 `⌘V` `⌘C` `⌘X` `⌘A` `⌘Z` 由 App 自己实现（`LSUIElement` 无菜单栏，标准编辑动作没有可路由入口）
- **不挡操作**：按延时自动收起；鼠标一离开扇面半径**立刻点击穿透**
- **菜单栏兜底** `⌜`：显示 / 编辑模式 / 添加网址 / 退出
- **登录自启**：`install.sh` 注册 LaunchAgent

**环境**：macOS 13+、Swift 5.9+（`xcode-select --install`）

**安装**

```bash
git clone https://github.com/<你的名字>/corner-fan.git
cd corner-fan

./install.sh          # 构建 → 装到 /Applications → 注册登录项 → 启动
./install.sh --uninstall
```

只想要 `.app`：`./build.sh release`（产物在 `dist/CornerFan.app`）。`build.sh` 会先走 SwiftPM，如果因为
新装 Command Line Tools 缺 `Platforms/` 目录导致 `xcrun` 报错，会自动退回 `swiftc` 直接编译——工程无外部依赖，结果等价。

Bundle ID 默认是 `com.example.cornerfan`（登录项的名字和 App 的 WebKit 数据目录都用它）。想换成自己的，改 `Resources/Info.plist` 里的 `CFBundleIdentifier` 和 `install.sh` 顶部的 `BUNDLE_ID` 即可。

**使用方法**

| 动作 | 操作 |
|---|---|
| 呼出扇面 | 鼠标移到**屏幕右下角** |
| 打开 | 单击对应格子 |
| 收起 | 鼠标移开（按设定延时）或按 `Esc` |
| 进出编辑模式 | 点角落的圆形 `+`（会变成 `×`） |
| 加文件 / App | **编辑模式**下从访达拖到格子 |
| 重排 | **编辑模式**下把一个已填格子拖到另一个格子上，两者交换 |
| 替换 | 拖到已占用的格子：新的占位，旧的自动挪到第一个空位 |
| 加网址 | **编辑模式**下点空格子打开「添加到这里」卡片 → 写网址 |
| 加剪贴板内容 | 打开卡片后点 **📋**：网址填进输入框等你确认；文件直接添加（路径没法显示在网址框里） |
| 粘贴网址 | 任意处复制后，在输入卡片里按 `⌘V` |
| 让某个站点保持登录 | 右键该网址条目 →「设为保持登录」。之后点它是**浏览器 + CornerFan 自己的窗口**一起开；在那个窗口里登录一次，关掉浏览器也不会退登。右键「关闭它的窗口」可结束它 |
| 删除 | 编辑模式点格子上的红 `×`，或右键 →「移除此快捷方式」；toast 里 5 秒内可**撤销** |
| 调不透明度与延时 | 编辑模式下拖设置环上的两条弧形滑块（整块弧环任意位置都能按下起拖） |

拖拽过程中（且只有编辑模式下）热区会从 10px 放宽到 110px，不用精确戳那个角。

**浏览器里预览**：直接打开 `demo/corner-fan-demo.html`（与 App 同一份界面，示例数据为占位内容）。
支持 hash 直接进入某个状态：`#open` / `#edit` / `#ask` / `#hover`。

**隐私**

- 普通网址是交给系统默认浏览器打开的，App 不会替你加载
- 为了画网址条目的图标，页面会向**站点自己的域名**请求 `favicon.ico`（再退 `apple-touch-icon.png`），不经过任何第三方图标服务
- 被标记为**「保持登录」**的网址是例外：这类页面由 App 自己加载（内置 `WKWebView`），以便持有登录态。它们的 cookie 存在 CornerFan 自己的 `WKWebsiteDataStore` 里（本机磁盘，**不进你的浏览器 profile**）；取消勾选后 App 就不再加载那个页面
  - 对这些页面，**会话 cookie**（没有过期时间的那些，SSO 登录通常是这种）会被改写成 30 天有效，这样重启后仍保持登录。这是有意为之的取舍：会话寿命会超过"关掉标签页"原本的设定。不想要就别勾选
- 不上传、不同步任何数据；配置存在本机 `UserDefaults`（不透明度、延时、常驻网址清单）和页面 `localStorage`（快捷方式本身）。**图标不落盘**，每次启动按路径重取
- 无统计、无账号、无遥测、无自动更新
- 唯一会写文件的地方是调试日志 `~/Library/Logs/CornerFan.log`

**已知限制**

- 系统自带触发角的列表是私有的，第三方无法注册；全局鼠标轮询是等效做法，且不需要权限
- **上限 20 格**。外层用 8 而不是 6：6 格时弧间距 83px（内圈 63px），肉眼看着空一截；8 格时是 62px，内外一致。代价是**填满时最外圈首尾两个格子距屏幕边只有约 6px**
- 图标每次启动重取（不写盘），刚启动那一下可能短暂显示首字母占位
- 鼠标轮询 50ms 一次，进程常驻不休眠
- `build.sh` 用的是**临时签名**（`codesign --sign -`）；要分发需要你自己的 Developer ID
- 输入框需要 App 处于激活态，因此会在输入瞬间把激活策略从 `.accessory` 临时切成 `.regular`，Dock 图标可能闪现一瞬
- 界面目前**只有中文**，英文文案欢迎 PR

**测试**：`Tests/DragReaderTest/main.swift` 是无依赖的断言集，覆盖 Chrome / Safari / Firefox / 访达四种剪贴板形态以及各类必须拒绝的输入。

```bash
swiftc -O Sources/CornerFan/DragReader.swift Tests/DragReaderTest/main.swift -o /tmp/dragtest && /tmp/dragtest
```

**许可**：MIT
