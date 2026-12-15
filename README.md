<p align="center">
  <img src="docs/icon.png" width="128" alt="ClipTyper icon">
</p>

<h1 align="center">ClipTyper</h1>

<p align="center">
  A macOS menu-bar app that types your clipboard as keystrokes.<br>
  For remote sessions where paste is blocked, truncated or unreliable.
</p>

<p align="center">
  <img src="docs/panel.png" width="350" alt="ClipTyper panel">
</p>

## What it is for

Remote-control tools often refuse to paste, or cut the paste short. ClipTyper works around
that: copy a script on the Mac, click into the remote window, press a shortcut, and the text
is typed in key by key as if you had typed it yourself.

Tested with:

- Windows App (Microsoft Remote Desktop / RDP)
- Datto RMM web remote
- ScreenConnect

## Features

- Global shortcut (default ⌃⌥V) that you can rebind to any key combination or a single F-key
- Small progress bar at the top of the screen while typing; **Esc** stops it
- Stops by itself if another app comes to the front, so the rest of the text never lands in
  the wrong window
- Warnings before typing starts: Caps Lock on, characters that cannot be typed, very long text
- Menu-bar panel with an on/off switch, clipboard size, speed and mode controls
- Two typing modes:
  - **Key presses**: real US-layout key presses. This is the mode for RDP, ScreenConnect and Datto
  - **Unicode**: sends characters directly, in any language, for Mac apps and VNC
- Converts tabs to spaces, so Tab does not trigger autocomplete in PowerShell
- **PowerShell mode**: line breaks typed as Shift+Return, so a multi-line script arrives as one
  block and runs once at the end
- Optional **snippets**: save text you type often and type it from the panel, or with
  ⌃⌥1 to ⌃⌥9 from any app; export and import them as a file
- Replaces curly quotes and long dashes with their plain forms in Key presses mode
- Optional: clear the clipboard after typing, for passwords. It is kept if any character was skipped
- Launch at login
- No network access, and the clipboard text is never shown or stored (snippets are stored,
  see [Snippets](#snippets))

## Install

Requires macOS 13 or newer. Runs on Apple silicon and Intel Macs.

### Download

1. Download the zip from the [latest release](https://github.com/cutthroat361/ClipTyper/releases/latest) and unzip it.
2. Move `ClipTyper.app` to the Applications folder.
3. The app is not notarized by Apple, so run this once in Terminal:
   ```
   xattr -dr com.apple.quarantine /Applications/ClipTyper.app
   ```
4. Open ClipTyper.

### Build from source

Needs the Xcode Command Line Tools (`xcode-select --install`).

```
git clone https://github.com/cutthroat361/ClipTyper.git
cd ClipTyper
./setup-signing.sh
./build.sh
```

`setup-signing.sh` is a one-time step, explained under
[Keeping the permission across rebuilds](#keeping-the-permission-across-rebuilds).
`build.sh` compiles the app, installs it into `/Applications` and starts it.

### Permission

On first start, allow ClipTyper under **System Settings > Privacy & Security > Accessibility**.
macOS requires this permission for any app that presses keys for you.

## Use

1. Copy the text.
2. Click into the remote window (Notepad, PowerShell, a login field).
3. Press ⌃⌥V.

A small bar at the top of the screen shows the progress. Press **Esc**, press the shortcut
again, or click the menu-bar icon to stop.

Typing also stops by itself if another app comes to the front: you clicked something else, or
a window popped up. Key presses always go to the app in front, so without this the rest of the
text would land there. The bar says which app took over. Switching between windows of the same
app (two RDP sessions in Windows App, say) is not noticed.

<p align="center">
  <img src="docs/hud.png" width="305" alt="Progress bar and warning shown at the top of the screen">
</p>

Click the keyboard icon in the menu bar to change the shortcut, the speed or the mode.

### Warnings

If something looks wrong, ClipTyper does not start typing. It shows the reason at the top of
the screen and waits a few seconds: press the shortcut again to type anyway, or Esc to cancel.

| Warning | What it means |
| --- | --- |
| Caps Lock is on | Letters may arrive in the wrong case. |
| Characters will be skipped | The text has characters with no key on a US keyboard (Cyrillic, emoji, arrows). Key presses mode leaves them out. |
| Long text | Typing will take a minute or more. |

The same warnings appear in the panel. The **Type Clipboard** button there starts right away.

### PowerShell mode

Normally every line break is typed as Return, so a PowerShell console runs each line as soon
as it arrives. A script with an `else` on its own line then fails, and a mistake halfway
through still runs everything before it.

With **PowerShell mode** on, line breaks are typed as Shift+Return, which in PowerShell adds a
line without running it. The whole script arrives as one block: press Return to run it, or
turn on **Press Return at the end**. Line breaks at the very end of the text stay ordinary
Returns.

It also helps in chat boxes (Teams, Slack) where Return sends the message. In cmd,
Shift+Return is just Return, so the mode makes no difference there.

### Snippets

Turn on **Snippets** in the panel's options to show a Snippets card. Click **+** to add a
snippet, or to save what is on the clipboard as one. Click **Type** next to a snippet to type
it into the window you were in, with the same settings as the clipboard. Turning the option off
hides the card, switches off the snippet shortcuts and keeps the snippets.

**Shortcuts**: ⌃⌥1 types the first snippet, ⌃⌥2 the second, up to ⌃⌥9 for the ninth, from
any app, just like the main shortcut. The panel shows each snippet's shortcut next to it.
Right-click a snippet and choose **Move Up** or **Move Down** to change which one gets which
number. Warnings work the same way: press the same snippet shortcut again to type anyway.

**Backup**: the **⋯** menu on the Snippets card has **Export Snippets…**, which saves all
snippets to a JSON file, and **Import Snippets…**, which reads one back, on this Mac or
another. Importing keeps the snippets you have. A snippet that came from this Mac replaces its
older version instead of appearing twice.

Snippets are saved unencrypted in ClipTyper's settings on your Mac, so do not store passwords
in them. An exported file is plain text too: anyone who opens it can read the snippets.

## Things to know

- **Remote keyboard layout must be English (US)** in Key presses mode. ClipTyper presses
  physical keys, and the remote machine decides which character each key produces.
- **Caps Lock on the remote machine** cannot be seen from the Mac. Only the Mac's own
  Caps Lock is checked.
- **Dropped characters on a slow link**: raise the per-character delay to 15–20 ms.
- **Editors that auto-indent or auto-close brackets** (PowerShell ISE, VS Code) will change
  typed code. Notepad and the console do not.
- **F-keys on a MacBook** only act as F-keys with Fn held, unless "Use F1, F2, etc. keys as
  standard function keys" is turned on in Keyboard settings.
- **The shortcut is global**: the combination you choose no longer reaches other apps or the
  remote session while ClipTyper is switched on. The same goes for ⌃⌥1 to ⌃⌥9 while snippets
  are on, but only for the numbers that have a snippet. Esc is only taken over while ClipTyper
  is typing or showing a warning.

## Keeping the permission across rebuilds

macOS ties the Accessibility permission to the app's signing identity. Without a certificate
every build counts as a new app, and the permission has to be granted again each time.

Run this once:

```
./setup-signing.sh
```

It creates a self-signed certificate named `ClipTyper Local` in your login keychain. From
then on `build.sh` signs every build with it:

- During the next build macOS asks whether `codesign` may use the key. Enter your Mac login
  password and click **Always Allow**.
- Allow ClipTyper under Accessibility one last time. Later builds keep the permission.

If the script fails, the same certificate can be made by hand: **Keychain Access >
Certificate Assistant > Create a Certificate…**, name `ClipTyper Local`, identity type
Self-Signed Root, certificate type Code Signing.

Apps downloaded from the Releases page are not signed with your certificate, so updating
that way asks for the permission again.

## Build options

```
./build.sh               build, install into /Applications and start the app
./build.sh --zip         also write dist/ClipTyper-<version>.zip
./build.sh --no-install  build only; nothing on this Mac is changed
./build.sh --native      build for this Mac's processor only (faster, not for sharing)
```

The app is built as a universal binary, so one copy runs on Apple silicon and Intel.

## Releasing a new version

1. Change the number in the `VERSION` file and commit it.
2. On GitHub, open **Actions > Release > Run workflow**.

GitHub builds the universal app, creates the tag `v<version>` and publishes the release with
the zip attached. Pushing a tag named `v<version>` does the same.

Every push is also built and tested automatically (the **Build** workflow).

## Project layout

```
Sources/ClipTyper/
  main.swift             entry point
  AppDelegate.swift      menu-bar icon and the panel that opens from it
  AppModel.swift         settings, the shortcuts, and the "type the clipboard" flow
  PanelView.swift        the panel's layout
  HUD.swift              the on-screen progress bar
  Typer.swift            posts the key events
  HotKeyCenter.swift     global shortcuts
  Shortcut.swift         shortcut model and its display name
  KeyMap.swift           which physical key produces which character
  TextPreparation.swift  text clean-up, line breaks, pre-typing checks and estimates
  FocusGuard.swift       stops typing when another app comes to the front
  Snippets.swift         saved snippets, their shortcuts and backup file, and the editor
Tests/ClipTyperTests/    unit tests for the key map, the text checks and snippets
Resources/AppIcon.icns   app icon
build.sh                 builds, signs and installs the app
setup-signing.sh         one-time signing certificate
VERSION                  version number
```

Run the tests with `swift test` (needs full Xcode, not only the Command Line Tools).

## License

MIT. See [LICENSE](LICENSE).

## Credits

Inspired by [ArbenP/TypeClipboard](https://github.com/ArbenP/TypeClipboard) for macOS and
[jlaundry/TypeClipboard](https://github.com/jlaundry/TypeClipboard) for Windows.
