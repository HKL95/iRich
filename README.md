# iRich

A private money manager for iPhone. Records stay on the phone, with no account and no ads.

[FEATURES.md](FEATURES.md) lists what the app does and what is still missing.

## Layout

- `Core` holds the data model and every calculation, with tests. It has no interface code, so it also runs on Linux.
- `App` is the SwiftUI app. `Widget` holds the widgets. `Shared` is used by both.
- `project.yml` describes the Xcode project. The `.xcodeproj` is generated and not stored.

## Building

Each push to `main` runs [the build](.github/workflows/build.yml): the tests on Linux, then Xcode on a Mac. The IPA appears under Releases, along with screenshots.

The IPA is not signed by Apple, because that needs a developer certificate. Install it with a tool that signs with your own Apple ID, such as Sideloadly or AltStore. With a free Apple ID, the app has to be signed again every 7 days.

To open the project on a Mac:

```
brew install xcodegen
xcodegen
open iRich.xcodeproj
```

To run the tests: `cd Core && swift test`

## Adding to the data model

Data is one JSON file. Make any new stored property optional, so files saved by older versions still open.
