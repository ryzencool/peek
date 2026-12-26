<img src="docs/icon.png" width="96" alt="">

# Peek

[简体中文](README.zh-CN.md)

Watch UI tests run without being interrupted by them.

Tests go on in the background while a small live picture of the app or device floats in a corner of the screen. Click it to bring the app to the front, look closer or take over; click again to send it back. The test does not miss a step.

<img src="docs/peek.png" width="720" alt="Peek's floating window over a running test, and over one that failed">

Made for apps built with [NSH](https://github.com/longbridge/nsh) and tested with `nsh test`, and for simulators, emulators and Chromium pages driven by [Argent](https://github.com/software-mansion/argent). Any other app can be watched from the menu bar.

## Use

Put `peek` before the command you already run:

```sh
peek nsh test form.test.tsx --target macos --headless
```

Output, input, signals and the exit code stay the same, and Peek opens by itself. It works through scripts too: `peek pnpm test`.

Devices need no command: one that Argent uses shows by itself, and goes three minutes after it was used last. To see whether a test on it passed, and why not:

```sh
peek argent e2e run checkout
```

Click a device to take it in your own hands, large, without Device Hub: the mouse is a finger, two fingers scroll, and the keyboard types. A swipe up from the lower edge goes home on iOS; the right mouse button is Back on Android. Click elsewhere to send it back.

| To | Do |
|---|---|
| Bring the app to the front, or send it back | Click the picture, or press ⌃⌥P; turning to another app also sends it back |
| Move it | Drag; it glides into a corner. Hold ⌘ as you let go to leave it right there |
| Resize it | Drag the corner with the arc, or an edge beside it, or pinch; the size is kept |
| Put it aside | Push it over the left or right side of the screen; click what stays out to get it back |
| Switch between tests that run at once | Click a tab, or swipe over the picture with two fingers |

A passed test gets a check mark and goes away. A failed one stays, and says why, until you click it or run the test again.

Tests started with `peek`, and devices, need no permission. Watching other apps needs the one to record the screen.

## Install

Needs macOS 26, Xcode 26 and Rust.

```sh
git clone https://github.com/ryzencool/peek.git && cd peek
scripts/install.sh    # Peek.app in /Applications, `peek` in ~/.local/bin
```

## How it works

- `cli/` (Rust) is the `peek` command. It runs yours as it is, and loads a small helper into the apps it starts.
- `cli/agent/` is that helper. An app run by `nsh test --headless` cannot be brought forward from outside: it may not become active, and its windows lie below the desktop. From inside it can. The helper also tells Peek the ids of its windows' layers, and Peek shows those layers themselves: nothing is recorded or copied.
- `app/` (Swift) is Peek.
- A tool that drives devices is an adapter, `DeviceTool` in `app/Sources/PeekKit/Devices.swift`: which devices it has open, when each was used, and where its screen and touches are. `Argent.swift` is the first. It asks Argent's own server on this Mac, and never starts a device or a service.
- They talk over Unix sockets in `~/.peek`, and nobody waits for anybody: without Peek, the test runs all the same.

Showing another app's layers and giving it the front use macOS interfaces that are not public, so a new macOS may break them. The helper is loaded only into what you start with `peek`, and not into apps that macOS protects from it.

## Test

```sh
swift test && cargo test    # the logic
scripts/e2e.sh              # real tests, real pictures and mouse events, in windows nobody sees
```

`scripts/e2e.sh` needs the `nsh` command. It takes neither the front, the keyboard nor the mouse, and fails if a window of its own shows even for a moment. `scripts/e2e.sh argent` looks at the devices Argent has open right now, without touching them. `scripts/front.sh` does take the front, three times in about ten seconds.

## License

[MIT](LICENSE)
