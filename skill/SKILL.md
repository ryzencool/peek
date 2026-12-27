---
name: peek
description: Run UI tests with `peek` in front, so that the person can watch them live in a corner of the screen; look at pictures of how a run went, also beside the last one that passed; and have the person look at a result and draw on it. Use whenever you run, check, fix or improve an app with a UI on this Mac - a desktop app (NSH, Electron), one on a simulator, an emulator or a phone, or a web page tested in a browser without a window.
---

# Peek

Peek shows the tests that run in the background as a small live picture in a corner of the
person's screen, and records them. If `peek` is not on the PATH, run the same commands without
it, and don't mention it.

## Run

Put `peek` before the command that opens the app or the page, or before a script that runs one:

    peek nsh test note-find.test.tsx --target macos --headless
    peek nsh test note-find.test.tsx --target ios --device <id>
    peek argent e2e run checkout --device <id>
    peek pnpm test                 # Playwright, Electron

- Output and exit code stay the same. Not before builds or unit tests: they open no window.
- On a device, name it (`--device`, `--udid`, `ANDROID_SERIAL`). Devices driven through Argent's
  own tools show by themselves, without `peek`. Browsers stay headless; Chromium only.
- Name the test file after what it shows: that is its name in Peek. At most 3 at once.
- To mend a failed test, run the same file from the same folder again: it takes the place of the
  failed one.

## Look

A run that fails ends with lines that begin with `peek:`. They name pictures: how it looked when it
failed, and how it looked at that point when it last passed. Read them before you change code.

    peek show                      # the tests recorded in this project, what still fails first
    peek show note-find            # why it failed, its key pictures, where it began to differ

`peek show` also works for a test that passed: read its sheet, one picture with all key moments,
to check a change to the UI with your own eyes.

If it says a person had the app in their hands, or the code is above 128 (stopped), it is not a
bug yet: run it again first.

## Ask the person

When a change to the UI is done and it is a matter of taste, or you are asked to show it:

    peek review note-find -m "Is the empty state better now?"

It shows the last recording of that test in the corner of the person's screen, and waits until they
answer. They may draw on the pictures and write; the answer names those pictures. Read them, mend
what is marked, run the test again, and ask again if need be. It takes as long as the person does:
run it in the background if you can, and go on with something else; never answer for them. Ask once
for a finished piece of work, not after each step.

## Leave to the person

Bringing a test to the front, and quitting, hiding or setting up Peek.
