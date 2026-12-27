<img src="docs/icon.png" width="96" alt="">

# Peek

[Website](https://peek.dinoai.fun) · [简体中文](README.zh-CN.md)

Watch UI tests run without being interrupted by them.

Tests go on in the background while a small live picture of the app or device floats in a corner of the screen. Click it to bring the app to the front, look closer or take over; click again to send it back. The test does not miss a step.

<img src="docs/peek.png" width="720" alt="Peek's floating window over a running test, and over one that failed">

It shows Mac apps tested with [NSH](https://github.com/longbridge/nsh)'s `nsh test`, Electron apps, iOS simulators, Android emulators and phones, and the browsers [Playwright](https://playwright.dev) and Puppeteer run without a window; and whatever [Argent](https://github.com/software-mansion/argent) drives, or agents do in [ego lite](https://github.com/citrolabs/ego-lite). Any other app can be watched from the menu bar.

## Use

Put `peek` before the command you already run:

```sh
peek nsh test form.test.tsx --target macos --headless
```

Output, input, signals and the exit code stay the same, and Peek opens by itself. It works through scripts too: `peek pnpm test`. A run that opens several apps or pages shows one after the other.

A test on a device needs to be known by it. Peek sees which simulator `xcrun simctl` starts the app on, and otherwise goes by `--device`, `--udid`, `-destination`, `ANDROID_SERIAL`, or the only Android device there is:

```sh
peek nsh test form.test.tsx --target ios
peek maestro --device emulator-5554 test buy.yaml
peek argent e2e run checkout
```

A device that Argent uses shows without any command, and goes three minutes after it was used last. Every other that runs is in the menu.

So does a task space of an agent in ego lite, while that runs. ✋ means it is your turn there: a click brings ego lite to the front. Your own spaces are never shown, and nothing from ego lite is recorded, as agents are signed in there as you are.

Click a device to take it in your own hands, large, without Device Hub: the mouse is a finger, two fingers scroll, and the keyboard types. A swipe up from the lower edge goes home on iOS; the right mouse button is Back on Android. Click elsewhere to send it back. On an iOS simulator, touches need Argent; the picture does not. A page takes the mouse and the keyboard as they are.

| To | Do |
|---|---|
| Hold the test, and let it go on | Move the mouse over the picture and click ❚❚. The app stays alive, and the test's time limit waits too |
| Bring the app to the front, or send it back | Click the picture, or press ⌃⌥P; turning to another app also sends it back |
| Move it | Drag; it glides into a corner. Hold ⌘ as you let go to leave it right there |
| Resize it | Drag the corner with the arc, or an edge beside it, or pinch; the size is kept |
| Put it aside | Push it over the left or right side of the screen; click what stays out to get it back |
| Switch between tests that run at once | Click a tab, or swipe over the picture with two fingers |

While an app is in front the test waits, so the two of you don't click at once; ▶ beside the button lets it go on all the same. What Argent's own tests do on a device can't be held.

A passed test gets a check mark and goes away. A failed one stays, and says why, until you close it or run the test again; a click opens its recording. If you had the app in your hands before, it is orange: that may be why.

### Find out what went wrong

Runs started with `peek` are recorded, a few pictures a second. Click a failed one, or choose **Test Recordings** in the menu bar: every test is a card, by project, with those still failing first. Move the mouse across a card to go through its run; click it to look closer.

- **Where it broke.** A test opens at the picture it failed on, with the reason and the line of code beside it; a click opens that line in your editor. Below are the pictures in which something changed.
- **What changed.** Beside the last run that passed, from the moment the two part, with what differs marked.
- **Draw on it.** With the pen, an arrow or a box, or click with Aa and write, right on any picture. Drag what is there to move it. ⌘C copies the picture with all of it, to paste wherever you talk to your agent (⌃V in Claude Code).
- **Hand it all over.** ⌘⏎ copies words instead: where the picture is, the reason, the code and the command to run it again.
- **Run it again**, in the background, and see it beside the run before.
- **Take it along**, as a picture or a short video. What stood still is cut short, and what was held is left out.

| Key | |
|---|---|
| ← → | The picture before, or after |
| ↑ ↓ | The test before, or after |
| Space | Play |
| Esc | Back to all tests |
| ⌘C | Copy the picture |
| ⌫, ⌘Z | Delete what was drawn last, or else the run; and bring back |

### Agents

An agent that runs its tests with `peek` sees them too. A run that fails ends with a few lines that name pictures: how it looked then, and how it looked at that point when it last passed.

```sh
peek show                                    # the tests recorded in this project
peek show form                               # one of them: why it failed, and its key pictures on one sheet
peek review form -m "Is the spacing right?"  # asks you, and waits for your answer
```

A review comes up in the corner of the screen, with the question. Click it, draw on the picture if something is wrong, and press ⌘⏎: the agent has your answer, with nothing to copy and paste. The command waits as long as you take.

**Teach agents to use Peek**, in Settings, installs a skill for Claude Code, Codex and Cursor; so does `peek skill --install`.

Recordings stay on this Mac, in `~/.peek/records`, readable by you alone: the last 20 runs of each test, for two weeks and up to 2 GB, unless Settings say otherwise. Each becomes a video of a few hundred KB to a few MB.

Tests started with `peek`, and devices, need no permission. Watching other apps needs the one to record the screen.

## Install

[Download Peek.dmg](https://github.com/ryzencool/peek/releases/latest/download/Peek.dmg), drag it to Applications, open it, and turn on **Use peek in Terminal**. Needs macOS 26 and Apple silicon.

To build it yourself, with Xcode 26 and Rust:

```sh
git clone https://github.com/ryzencool/peek.git && cd peek
scripts/install.sh    # Peek.app in /Applications, `peek` in ~/.local/bin
```

## How it works

- `cli/` (Rust) is the `peek` command. It runs yours as it is, and loads a small helper into the apps it starts.
- `cli/agent/` is that helper. An app run by `nsh test --headless` cannot be brought forward from outside: it may not become active, and its windows lie below the desktop. From inside it can. The helper also tells Peek the ids of its windows' layers, and Peek shows those layers themselves: nothing is recorded or copied.
- Holding a test stops the programs that give the app its orders, not the app; and the clock those go by stands still meanwhile (`cli/src/hold.rs`, `cli/agent/loader.c`). Should Peek go away, the test goes on by itself.
- `app/` (Swift) is Peek.
- A tool that drives devices is an adapter, `DeviceTool` in `app/Sources/PeekKit/Devices.swift`: which devices there are, when each was used, and its screen and touches. `Simulators.swift` shows the memory a simulator draws to, without a copy; `Android.swift` asks the `adb` server for a film of the screen; `Pages.swift` finds the headless Chromium a run started, by its developer tools; `Argent.swift` asks Argent's own server; `Ego.swift` has a small script in ego lite pass on what agents' spaces look like, which ends when Peek does. Looking never starts a device or a service.
- A headless Chromium that Playwright starts can only be seen by Playwright. Under `peek` it is also given a debugging port, open to this Mac alone.
- They talk over Unix sockets in `~/.peek`, and nobody waits for anybody: without Peek, the test runs all the same.

Showing another app's layers and giving it the front use macOS interfaces that are not public, so a new macOS may break them. The helper is loaded only into what you start with `peek`, and not into apps that macOS protects from it.

## Test

```sh
swift test && cargo test    # the logic
scripts/e2e.sh              # real tests, real pictures and mouse events, in windows nobody sees
```

`scripts/e2e.sh` needs the `nsh` command. It takes neither the front, the keyboard nor the mouse, and fails if a window of its own shows even for a moment. `scripts/e2e.sh devices` looks at the devices there are on this Mac right now, without touching them. `scripts/front.sh` does take the front, three times in about ten seconds.

To release: raise the version in `Info.plist` and `Cargo.toml`, write `docs/releases/<version>.md`, push, and run `scripts/release.sh --publish`.

## License

[MIT](LICENSE)
