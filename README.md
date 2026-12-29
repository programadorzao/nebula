# Nebula

[Português](README.pt-BR.md)

A maintenance app for macOS, written in Swift and SwiftUI: it frees up space,
shows what is slowing the Mac down, keeps it awake, schedules when it turns on
and shuts down, and more. Free, with no ads, no account and no telemetry.

In English and Brazilian Portuguese: it follows the Mac's language, and you can
change it in Settings.

![Home screen](docs/img/home.png)

## What's in it

- **Home**: junk scan, disk space, power and shortcuts at a glance
- **System Junk**: caches, logs, device backups, incomplete downloads,
  installers, project artifacts, Xcode cache
- **Large & Old**: large or unused files, filtered by kind and age
- **Duplicates**: compared by hash, and checked again when removing
- **Uninstaller**: removes an app and what it left in `~/Library`
- **Open Apps**: memory and processor of each app and of heavy processes, close
  or force
- **Login Items**: login items and LaunchAgents/LaunchDaemons
- **Space Map**: browse folder by folder, by size
- **Disks**: mounted volumes, eject, junk specific to external disks
- **Trash**: look inside, restore and empty
- **Tune-up**: 8 maintenance actions
- **Keep Awake**: for a while, until a time or until an app or command finishes;
  external screen only
- **Schedule**: turn on, sleep and shut down, with pauses and Brazilian holidays
- **Magic Lid**: with a second screen, lowering the lid turns off the Mac's own
- **Audio**: keep your microphone and output when Bluetooth headphones connect, with
  a plan B, and widgets to switch with one click
- **Locks**: keyboard, mouse and screen, to clean the Mac

There are also widgets, a panel in the menu bar and the option to open when the
Mac starts.

## Install

You need **macOS 26** or later and **Xcode 26** or later. There is no ready-made
download yet: you build it on your Mac.

```bash
git clone https://github.com/programadorzao/nebula.git
cd nebula
./Scripts/build-app.sh
cp -R dist/Nebula.app /Applications/
open /Applications/Nebula.app
```

To update, quit Nebula and delete the old `/Applications/Nebula.app` before
copying the new one.

**Certificate:** the script uses your *Apple Development* certificate, if you
have one. You can create it with a free Apple account, in Xcode, under
Settings › Accounts › Manage Certificates. Without it the app is signed ad hoc:
widgets may not work, and permissions have to be granted again after each build.
To choose between several, put the name or the SHA-1 in `Scripts/signing.local`.

**Permissions:** *Full Disk Access* is for the Trash and for measuring the whole
disk, and *Accessibility* is for the locks.

## Safety

- Anything that can be lost goes to the Trash by default; deleting permanently
  is an explicit choice, never the default.
- Every removal asks for confirmation first.
- Tune-up actions that need administrator rights use the native macOS dialog
  (`osascript … with administrator privileges`); the app never reads or stores
  the password.
- Even so, Nebula removes files. Read the list before confirming and keep a
  backup. It comes with no warranty (see the [license](LICENSE)).
- Some features use parts of macOS with no public documentation, such as the
  brightness of the built-in screen and the lid sensor. A system update may
  break them.

## Develop

```bash
swift run
```

### Check it without opening the app

```bash
swift build
.build/debug/Nebula --check all            # the rules: what gets removed, when a session ends…
.build/debug/Nebula --launch-check         # opens the window for about 16 s and checks that it responds
.build/debug/Nebula --render screens home  # draws screens to PNG; takes accent=RRGGBB, scheme=light and --language en
```

The code is in `Sources/Nebula`: `Models`, `Services`, `Views`, `Support`,
`Language` and `Checks` (what `--check` runs). The widgets are in `Widgets`.
There are no third-party dependencies.

Interface texts are written in Portuguese, inside `L("…")`, and translated in
`Sources/Nebula/Language/English.swift`. `--check language` tells you what is
missing. To add a language, see the top of `Language.swift`. Comments are in
English. Run `--check all` and `--launch-check` before sending a pull request.

## License

[MIT](LICENSE)
