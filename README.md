# iRich

<img src="App/Assets.xcassets/AppIcon.appiconset/icon.png" width="96" alt="iRich app icon">

A private money manager for iPhone. Records stay on the phone, with no account and no ads. It needs iOS 26 or later and comes in English and Chinese.

![The Records, Accounts, money flow and new record screens](docs/screens.png)

## Features

- **Few taps:** make any record repeat with one tap, add what you record often from a row above the keypad, and let iRich choose the category from your note and the account you usually use. Delete without "are you sure?" questions, with Undo. Hold a card to move it, and tap its corner to change its size.
- **Records:** expenses, income and transfers with a calculator keypad, categories and subcategories, tags, payees, places, notes and photos. Enter them by hand, by text or speech, or from a receipt.
- **Accounts:** bank, card and wallet accounts with automatic logos, credit card statements, your own account types, several ledgers and many currencies with live rates. Investment accounts follow live prices from Singapore, Japan, Malaysia, Hong Kong, US and other markets, in any mix of currencies. Account cards show each holding's current price and today's change, read again as soon as you open the app and about every 15 seconds while it is open.
- **Planning:** budgets with pace, a forecast and suggestions from your spending; savings goals with ready-made plans, what is needed each month and one-tap next step; recurring records, templates, installments, loans, claims and refunds.
- **Statistics:** charts including money flow, spending map, daily heatmap and spending pace, on cards you can add, move and resize.
- **Live cards:** time, stock prices, news, weather, exchange rates and countdowns.
- **Shortcuts:** Siri, Shortcuts actions, links, widgets and an Apple Watch app with charts, rings, one-tap templates and watch face widgets. Hold the app icon to add a record or read a statement. Your own category rules file records by words in their description. Check Budget and Savings actions work in automations. One action for each job (Add Record, Smart Record, Find, Get Amount, Edit Records and more), with your own questions and replies, one-tap templates and lists that follow the ledger you choose.
- **Your data:** import from iCost, WeChat Pay, Alipay, Excel, CSV and banks' OFX, QFX and QIF files, read records out of PDF statements, screenshots, receipts and bank messages, export to Excel and CSV, back up to iCloud Drive (choose how many to keep, swipe left to delete one), and sync or share through a shared folder.
- **On a computer:** view and edit records over your own Wi-Fi.
- **Your look:** colours, lettering, wallpapers, moving effects, card layout, passcode and Face ID.

[FEATURES.md](FEATURES.md) has the full list and the limits.

## Screenshots

These use the app's sample data. It is dated around today, with a full current month.

**Statistics:** daily heatmap, when you spend, spending calendar and spending shape.

![Daily heatmap, when you spend, spending calendar and spending shape](docs/statistics.png)

**Accounts:** as bank cards, compact groups, bars or pies.

![Accounts shown as bank cards, compact groups, bars and pies](docs/accounts.png)

**Live cards and dark mode:** currencies compared, stock prices, adding a card and the records page at night.

![Currencies compared, stock prices, the card gallery and dark mode](docs/live.png)

## Install

iRich is not on the App Store. The IPA is unsigned, so you install it with a tool that signs it with your own Apple ID. With a free Apple ID it has to be signed again every 7 days.

**SideStore:** add this source, then install iRich from it.

```
https://github.com/HKL95/iRich/releases/latest/download/apps.json
```

**BariStore:** [BariStore](https://github.com/barismd/BariStore) runs inside a-Shell or a-Shell mini, and can use the same source.

**Other tools:** download the IPA from the [latest release](https://github.com/HKL95/iRich/releases/latest) and install it with a tool such as Sideloadly or AltStore.

| File | What it is |
|---|---|
| `iRich.ipa` | The one to install |
| `iRich-with-watch.ipa` | Adds the Apple Watch app, which a free Apple ID may not be able to install. In the app, More, About, **Include the Apple Watch app** chooses this copy for updates, or installs it over the current version |

## Updates

iRich looks for a new version while you use it, and you can check under More, About. A waiting one shows as a badge on More, without interrupting you. Tap it to see the new version and how it will be installed: through SideStore, BariStore or a download. It can turn on LocalDevVPN first, which SideStore needs for installing. SideStore or BariStore still asks before it installs, because iOS doesn't let an app update itself. BariStore replaces the installed iRich only when it signs with the same Apple ID as before.

## Support

If iRich is useful to you, you can [buy me a coffee](https://buymeacoffee.com/ninnx).

<a href="https://buymeacoffee.com/ninnx"><img src="https://img.shields.io/badge/Buy%20me%20a%20coffee-ffdd00?style=for-the-badge&logo=buymeacoffee&logoColor=black" alt="Buy me a coffee"></a>

## For developers

### Layout

- `Core` holds the data model and every calculation, with tests. It has no interface code, so it also runs on Linux.
- `App` is the SwiftUI app. `Widget` holds the widgets, `Watch` the Apple Watch app and `WatchWidgets` its watch face widgets. `Shared` is used by all three.
- `project.yml` describes the Xcode project. The `.xcodeproj` is generated and not stored.

### Building

Each push to `main` runs [the build](.github/workflows/build.yml): the tests on Linux, then the IPA and the app tests in Xcode on a Mac. It publishes both IPAs, screenshots and `apps.json` under Releases. A build is numbered 0.1.N, and one that fails the app test is marked as a pre-release.

Branches named `claude/**` are built and tested without publishing. Changes to `.md` files alone don't start a build.

`Scripts/release.py` writes the release notes and `apps.json`. The notes come from the `- ` lines in the commit on `main`.

### Releasing

Every release updates this README. Before a release, check the Features list, the Install and Updates sections, and the screenshots against what changed, and update [FEATURES.md](FEATURES.md) to match. Put the README update in the same change as the release, so the README is never behind the published version. A change that only edits `.md` files doesn't start a build, so a README-only change won't publish a release by itself. The publish step fails when `README.md` hasn't changed since the last release.

### Opening the project

On a Mac:

```
brew install xcodegen
xcodegen
open iRich.xcodeproj
```

To run the tests: `cd Core && swift test`

### Adding to the data model

Data is one JSON file. Make any new stored property optional, so files saved by older versions still open.

### Translating

`Scripts/zh-Hans.txt` holds the Chinese text, one `English=Chinese` line each. The build lists any text that has no Chinese yet.
