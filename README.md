# ShiftMate

A small macOS menu bar app that fixes text typed in the wrong keyboard layout — Russian instead of English or the other way round. `ghbdtn` becomes `привет`, `руддщ` becomes `hello`, and the layout switches so the next word comes out right.

[Русская версия](README.ru.md)

## What it does

- **Fixes the word by itself.** When a word is finished with a space and it only makes sense in the other layout, ShiftMate retypes it and switches the layout.
- **Double Shift fixes on demand.** Tap Shift twice to convert the last word or the selected text.
- **Undo a fix.** Tap the same Shift key twice within 10 seconds, before typing anything else or moving the cursor. Undoing an automatic fix adds the original spelling to the exception list.
- **Shows its state in the menu bar.** Working, double Shift only, paused, missing permission, or typing hidden by macOS Secure Input (with the name of the app that turned it on).
- **Per-app control.** Automatic fixing is off in terminals, code editors, password managers and remote desktops by default; any app can be switched on or off from the menu.

## How it decides

1. The macOS spelling dictionaries: the typed word is not a word in the active layout, and the same keys give a real word in the other one.
2. For words no dictionary knows (names, slang), letter-pair statistics of Russian and English: `ghbdtnbr` cannot be English, `приветик` looks Russian.
3. Two- and three-letter words must be on a short list. A preceding run of recognized words in the current language blocks these short fixes.

The automatic check skips mixed-case words and all-caps abbreviations. Punctuation can change because some English punctuation keys produce Russian letters.

## Privacy

- ShiftMate has no network client. It uses the macOS spelling service and keyboard layouts.
- The automatic buffer holds up to 48 keystrokes in memory. For manual correction and undo, ShiftMate can also read the active field and retain snapshots of up to 4,096 UTF-16 units in memory.
- Preferences include app settings and up to 300 original spellings from automatic fixes you undid. Use **Настройки… → Забыть запомненные слова** to clear those exceptions.
- Diagnostics can include the app identifier, key count, field check and whether events were sent. ShiftMate does not log the words themselves.
- ShiftMate skips corrections during macOS Secure Input and when it identifies a secure text field. A custom field may hide its role. Disabling corrections for an app does not stop the keyboard observer.

## Requirements

- macOS 13 or later.
- An English layout (ABC, U.S., British…) and a Russian one (Russian or Russian – PC) enabled in System Settings → Keyboard → Input Sources.
- Two permissions in System Settings → Privacy & Security: **Input Monitoring** (to see the keys) and **Accessibility** (to read the field and type the fix).

## Build and install

From the project directory, with a Swift 6 toolchain installed, run

```sh
scripts/test.sh          # unit tests
scripts/build-app.sh     # dist/ShiftMate.app and dist/ShiftMate.zip
```

Xcode or the Xcode Command Line Tools are required. Move `dist/ShiftMate.app` to Applications and open it.

The default build uses an ad hoc signature. macOS may block a downloaded build or ask for permissions again after a rebuild.

## Known limits

- Russian and English only. ShiftMate uses the first supported input source it finds for each language.
- When an app hides the text around the cursor, ShiftMate normally requires a dictionary match of at least three letters in addition to the usual checks. Explicitly enabling that app in the menu relaxes this extra check. In these fields, ShiftMate sends Backspace and replacement keystrokes without verifying the result. Compatibility varies by field.
- Without a readable field, selected text cannot be converted; the last typed word can.
- One-letter words are never fixed automatically.
- If you keep typing within a few milliseconds of the space, a fix can be skipped; press double Shift.

## Verification

TextEdit converted `ghbdtn rfr ltkf` to `привет как дела` during a typing test. The automated tests check both conversion directions with the installed layouts. A successful test does not establish compatibility with every editor. The dictionary evaluation can be skipped when a layout or dictionary is unavailable.

## Why it exists

I built ShiftMate for myself and have been using it on my own Mac. Then I learned about OpenAI's [Codex for Open Source](https://developers.openai.com/community/codex-for-oss) program and decided to share the app with everyone. This is the first project I have released as open source.

## How it works

`SwitcherCore` is pure Swift with no system calls: key-to-character mapping built from the installed layouts, the typed-word buffer, the decision policy and the bigram model. `SwitcherMac` holds the event tap (listen-only), Accessibility reads and the two ways of writing: a verified Accessibility replacement, and Backspace plus Unicode key events for fields that cannot be edited that way. `scripts/train_bigrams.py` regenerates the letter statistics from any Russian text folder and an English word list.

## License

MIT © 2026 Igor Graf. See [LICENSE](LICENSE).
