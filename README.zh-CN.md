<img src="docs/icon.png" width="96" alt="">

# Peek

[English](README.md)

看着自动测试跑，又不被它打断。

测试照常在后台跑，屏幕角落浮着一小块实时画面；想细看或自己动手，点一下它就到前台，再点一下放回去，测试一步都不耽误。

<img src="docs/peek.png" width="720" alt="Peek 的悬浮窗：一个正在跑的测试，一个失败的测试">

为用 [NSH](https://github.com/longbridge/nsh) 写、用 `nsh test` 测的 App，以及 [Argent](https://github.com/software-mansion/argent) 操作的模拟器和 Chromium 页面而做；其他 App 也可以从菜单栏里选来看。

## 用法

在原来的测试命令前加 `peek`：

```sh
peek nsh test form.test.tsx --target macos --headless
```

输出、输入、信号和退出码都和原来一样；Peek 没开时会自己打开。经过脚本的也行：`peek pnpm test`。

设备不用加命令：Argent 在用哪台，哪台就自己出现，三分钟没人用自己消失。想知道设备上的测试过没过、为什么没过：

```sh
peek argent e2e run checkout
```

点一下设备，它就放大到手里，不用开 Device Hub：鼠标是手指，两指滑动是滚动，键盘直接打字。iOS 从底边往上划回主屏，Android 点右键是返回。点别处就放回去。

| 做什么 | 怎么做 |
|---|---|
| 切到前台 / 放回后台 | 点画面，或 ⌃⌥P；转去用别的 App 时自动放回 |
| 挪位置 | 拖动，松手滑进角落；按住 ⌘ 松手则停在原处 |
| 改大小 | 拖带弧线的那个角或它旁边的两条边，也可以在触控板上捏合；下次还是这么大 |
| 先收起来 | 推到屏幕左右边外，点露出的那一条拿回来 |
| 几个测试一起跑 | 一个悬浮窗，一个测试一个标签：点标签切换，或在画面上两指左右滑 |

通过的打个勾，过两秒自己消失；失败的留着，写明原因，直到点掉或重跑。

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
- `app/`（Swift）：Peek 本身。`Sessions` 是哪些测试在跑，`Layout` 和 `Spring` 是画面放在哪、怎么过去，`Stage` 是鼠标，`Tabs` 是标签，`Flight` 是画面飞到真窗口的那一段，`Mirror` 是没有联络员的 App 的录屏，`DeviceFeed` 是设备的画面和触摸。
- 操作设备的工具各是一个适配器，即 `Devices.swift` 里的 `DeviceTool`：它开着哪些设备、各是什么时候用的、画面和触摸从哪走。第一个是 `Argent.swift`，只问本机上 Argent 自己的服务，从不替它启动设备或服务。
- 三者用 `~/.peek` 里的 Unix 套接字说话，每条消息一行 JSON，谁也不等谁：Peek 不在，测试照跑。

直接显示别的 App 的图层、把前台交给它，用的是 macOS 没有公开的接口，系统大版本更新后可能失效。联络员只装进你用 `peek` 启动的 App，受系统保护的 App 装不进去。

## 测

```sh
swift test && cargo test    # 逻辑
scripts/e2e.sh              # 真测试、真画面、真鼠标事件，全在看不见的窗口里
```

`scripts/e2e.sh` 不会占用前台、键盘或鼠标，也不许任何窗口露出来（露一下就算失败），截图在 `build/e2e/`。`scripts/e2e.sh argent` 看一眼 Argent 此刻开着的真设备，只看不碰。`scripts/look.sh` 会在屏幕角落露面几秒，`scripts/front.sh` 会真的把前台切走再切回来三次（约 10 秒），跑之前先问一声。

## 许可

[MIT](LICENSE)
