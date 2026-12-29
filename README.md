# iRich

A private money manager for iPhone, for iOS 26 or later. Records stay on the phone, with no account and no ads.

[FEATURES.md](FEATURES.md) lists what the app does and its limits.

## Layout

- `Core` holds the data model and every calculation, with tests. It has no interface code, so it also runs on Linux.
- `App` is the SwiftUI app. `Widget` holds the widgets and `Watch` the Apple Watch app. `Shared` is used by all three.
- `project.yml` describes the Xcode project. The `.xcodeproj` is generated and not stored.

## Building

Each push to `main` runs [the build](.github/workflows/build.yml): the tests on Linux, then Xcode on a Mac. The IPA appears under Releases, along with screenshots.

`iRich.ipa` is the one to install. `iRich-with-watch.ipa` adds the Apple Watch app, which a free Apple ID may not be able to install.

The IPA is not signed by Apple, because that needs a developer certificate. Install it with a tool that signs with your own Apple ID, such as Sideloadly or AltStore. With a free Apple ID, the app has to be signed again every 7 days.

## Updating

About, under More, looks for a new build here once a day and hands it to SideStore or [BariStore](https://github.com/barismd/BariStore), or downloads the IPA. It asks first in a window showing the new version and the method it detected, which can be changed there. It can turn on LocalDevVPN first, which SideStore needs for installing. Either app still asks before it installs, because iOS doesn't let an app update itself.

BariStore runs inside a-Shell or a-Shell mini, and replaces the installed iRich only when it signs with the same Apple ID as before.

SideStore and BariStore can also list new versions by themselves from this source: `https://github.com/HKL95/iRich/releases/latest/download/apps.json`. The build writes it with `Scripts/release.py`. A build that fails the app test is marked as a pre-release and left out.

## Opening the project

On a Mac:

```
brew install xcodegen
xcodegen
open iRich.xcodeproj
```

To run the tests: `cd Core && swift test`

## Adding to the data model

Data is one JSON file. Make any new stored property optional, so files saved by older versions still open.

## Translating

`Scripts/zh-Hans.txt` holds the Chinese text, one `English=Chinese` line each. The build lists any text that has no Chinese yet.
