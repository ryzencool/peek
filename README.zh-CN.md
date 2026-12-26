<img src="docs/icon.png" width="96" alt="">

# Peek

[English](README.md)

看着自动测试跑，又不被它打断。

测试照常在后台跑，屏幕角落浮着一小块实时画面；想细看或自己动手，点一下它就到前台，再点一下放回去，测试一步都不耽误。

<img src="docs/peek.png" width="720" alt="Peek 的悬浮窗：一个正在跑的测试，一个失败的测试">

能看的有：[NSH](https://github.com/longbridge/nsh) 用 `nsh test` 测的 Mac App、Electron App、iOS 模拟器、Android 模拟器和手机、[Playwright](https://playwright.dev) 和 Puppeteer 开的无窗口浏览器，以及 [Argent](https://github.com/software-mansion/argent) 操作的一切、Agent 在 [ego lite](https://github.com/citrolabs/ego-lite) 里开的页面；其他 App 也可以从菜单栏里选来看。

## 用法

在原来的测试命令前加 `peek`：

```sh
peek nsh test form.test.tsx --target macos --headless
```

输出、输入、信号和退出码都和原来一样；Peek 没开时会自己打开。经过脚本的也行：`peek pnpm test`。一次测试开了好几个 App 或页面，就一个接一个地显示。

在设备上跑的测试，得知道是哪台：`xcrun simctl` 在哪台模拟器上启动 App，Peek 看得到；别的看 `--device`、`--udid`、`-destination`、`ANDROID_SERIAL`，或者唯一的那台 Android：

```sh
peek nsh test form.test.tsx --target ios
peek maestro --device emulator-5554 test buy.yaml
peek argent e2e run checkout
```

Argent 在用的设备不用加命令，自己出现，三分钟没人用自己消失。其他开着的设备都在菜单里。

ego lite 开着时，Agent 在里面的任务空间也自己出现。出现 ✋ 是轮到你操作了，点一下切到 ego lite。你自己的空间从不显示；ego lite 里的画面从不录制，因为里面登录的是你的账号。

点一下设备，它就放大到手里，不用开 Device Hub：鼠标是手指，两指滑动是滚动，键盘直接打字。iOS 从底边往上划回主屏，Android 点右键是返回。点别处就放回去。iOS 模拟器看画面不需要 Argent，触摸需要；网页直接收鼠标和键盘。

| 做什么 | 怎么做 |
|---|---|
| 暂停 / 继续测试 | 鼠标移到画面上，点 ❚❚。App 照常活着，测试的超时也跟着停 |
| 切到前台 / 放回后台 | 点画面，或 ⌃⌥P；转去用别的 App 时自动放回 |
| 挪位置 | 拖动，松手滑进角落；按住 ⌘ 松手则停在原处 |
| 改大小 | 拖带弧线的那个角或它旁边的两条边，也可以在触控板上捏合；下次还是这么大 |
| 先收起来 | 推到屏幕左右边外，点露出的那一条拿回来 |
| 几个测试一起跑 | 一个悬浮窗，一个测试一个标签：点标签切换，或在画面上两指左右滑 |

App 在前台时测试自动等着，免得和你同时点；想让它接着跑，点按钮旁边的 ▶。Argent 自己的测试在设备上执行，暂停不了。

通过的打个勾，过两秒自己消失；失败的留着，写明原因，直到点掉或重跑。你动过之后才失败的是橙色：可能是你动的。

### 回放

用 `peek` 跑的测试都会录下来，每秒几张。失败的画面上有个圆按钮可以回放，菜单栏里有最近的几次。

- **哪里变了**：和上次通过时并排放，直接停在开始不一样的那一刻，不同的地方圈出来。
- **带走**：点最右边的按钮，短片就在剪贴板里，也可以直接拖出去。没动静的部分剪短，暂停的部分不要。

录像只在这台 Mac 的 `~/.peek/records` 里，只有你能读：每个测试留最近两次通过和一次失败，最多两周。菜单栏里可以关掉。

菜单栏里可以隐藏悬浮窗、登录时打开，也可以选任意 App 来看。设备和经过 `peek` 的测试不需要任何权限，看别的 App 才需要允许录屏；允许之后，直接用 `nsh test` 或 Argent 跑的测试也会自己出现。

## 装

需要 macOS 26、Xcode 26 和 Rust。

```sh
git clone https://github.com/ryzencool/peek.git && cd peek
scripts/install.sh    # 编译，装到“应用程序”，并把 peek 命令放进 ~/.local/bin
```

## 里面怎么回事

- `cli/`（Rust）：`peek` 命令。原样运行后面的命令，并给它启动的 App 装上联络员。
- `cli/agent/`：联络员，跑在被测 App 里面。`nsh test` 的 App 不能从外面切到前台（没有激活资格，窗口还在桌面之下），只能从里面切。它还把窗口的图层编号告诉 Peek，Peek 直接显示这些图层：不录屏、不复制、不占 CPU，窗口在哪里都是活的。
- 暂停：停住的是给 App 发指令的程序，不是 App，它们看的时钟也跟着停（`cli/src/hold.rs`、`cli/agent/loader.c`）。Peek 要是没了，测试自己接着跑。
- `app/`（Swift）：Peek 本身。`Sessions` 是哪些测试在跑，`Layout` 和 `Spring` 是画面放在哪、怎么过去，`Stage` 是鼠标，`Tabs` 是标签，`Flight` 是画面飞到真窗口的那一段，`Mirror` 是没有联络员的 App 的录屏。
- 操作设备的工具各是一个适配器，即 `Devices.swift` 里的 `DeviceTool`：有哪些设备、各是什么时候用的、画面和触摸从哪走。`Simulators.swift` 直接显示模拟器画图的那块内存，不复制；`Android.swift` 向 `adb` 服务要屏幕的视频；`Pages.swift` 通过开发者工具找到测试启动的无窗口 Chromium；`Argent.swift` 问 Argent 自己的服务；`Ego.swift` 让 ego lite 里的一小段脚本转来 Agent 空间的画面，Peek 一走它就结束。看的时候从不启动设备或服务。
- Playwright 启动的无窗口 Chromium 本来只有它自己看得见；经过 `peek` 时会多开一个调试端口，只对本机开放。
- 三者用 `~/.peek` 里的 Unix 套接字说话，每条消息一行 JSON，谁也不等谁：Peek 不在，测试照跑。

直接显示别的 App 的图层、把前台交给它，用的是 macOS 没有公开的接口，系统大版本更新后可能失效。联络员只装进你用 `peek` 启动的 App，受系统保护的 App 装不进去。

## 测

```sh
swift test && cargo test    # 逻辑
scripts/e2e.sh              # 真测试、真画面、真鼠标事件，全在看不见的窗口里
```

`scripts/e2e.sh` 不会占用前台、键盘或鼠标，也不许任何窗口露出来（露一下就算失败），截图在 `build/e2e/`。`scripts/e2e.sh devices` 看一眼本机此刻开着的真设备，只看不碰。`scripts/look.sh` 会在屏幕角落露面几秒，`scripts/front.sh` 会真的把前台切走再切回来三次（约 10 秒），跑之前先问一声。

## 许可

[MIT](LICENSE)
