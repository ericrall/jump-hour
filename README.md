# jump hour

A minimalist, pure-vector orbital jump-hour menu-bar clock and desktop widget suite for macOS.

**Designed by Eric Rall · [Rall Digital Design](https://rall.digital/clock/)**  
100% free · Zero tracking · Zero analytics · Zero network calls · Native Swift & SwiftUI

<p align="center">
  <img src="assets/macos-desktop.png" alt="jump hour macOS menu-bar icon, desktop widgets, and dark control panel" width="880" />
</p>

---

## Install (macOS 14+, Apple silicon)

### Homebrew (recommended)

```bash
brew install --cask ericrall/jumphour/jump-hour
```

### Direct notarized DMG

Download the Apple-notarized, stapled drag-to-Applications installer from **[rall.digital/clock](https://rall.digital/clock/)** or **[GitHub Releases](https://github.com/ericrall/jump-hour/releases/latest)**.

*(Official signed DMG and Homebrew builds include optional silent Sparkle 2 auto-updates signed with EdDSA. A free universal iPhone, CarPlay, StandBy, and Mac App Store build is also available via [rall.digital/clock](https://rall.digital/clock/).)*

---

## Features

- **Menu-bar jump-hour dial:** A bold central hour numeral with a minute bar or bead orbiting the rim. Digits are centered to exact pixels via CoreText glyph outlines (`CTFontCreatePathForGlyph`) so rounded numerals never sit 1–2 px off-center inside a 22–28 pt circle.
- **Hide System Clock + Notification Center click:** Optionally hides macOS's built-in menu-bar clock while letting a single click on the dial toggle Notification Center (`⌘`-click or right-click opens the dark control panel with a large sculptural digital clock and two-month calendar).
- **Desktop & Notification Center widgets (WidgetKit):**
  - **jump hour (default 12-hour, Minutes in Words):** Large stationary hour in the center with curved minute words orbiting the perimeter as the hand itself (plus Dot, Dash, Bar, Tapered, and Soft Taper styles).
  - **Calendar Date:** Matching circular typography — curved weekday at 12 o'clock, centered day number, and left-to-right curved month at 6 o'clock.
  - **Split Digital (`HH:MM` across two widgets):** Paired Hour and Minute tiles with overlapping rounded numerals and half-colon pearls bridging the physical gutter between widgets (plus combined Small and Medium Digital Time widgets).
  - **Adaptive Glass:** Pure vector foregrounds with container-only backgrounds adapt cleanly to Black, White, Clear, and Tinted desktop glass.
- **Display refinements:**
  - **Rounded Bottom Corners:** Matches the lower corners of built-in MacBook displays to the continuous radius of the upper bezel.
  - **Display Frame & Window Margin:** Smoothly extends the menu bar around window margins to hide stacked drop shadows, suspending automatically on displays running full-screen apps, Split View, or full-screen video.

<p align="center">
  <img src="assets/design-study.png" alt="jump hour Minutes in Words, Calendar Date, and Split Digital HH:MM widget pairs" width="460" />
</p>

Read the full typographic and geometric design record at **[rall.digital/clock/design](https://rall.digital/clock/design/)**.

---

## Build from source

Requires macOS 14+, Xcode 15+, and [XcodeGen](https://github.com/yonaskolb/XcodeGen). No Apple Developer account or signing keys are required for local builds:

```bash
brew install xcodegen
git clone https://github.com/ericrall/jump-hour.git
cd jump-hour
xcodegen generate
xcodebuild -project jump-hour.xcodeproj \
  -scheme jump-hour \
  -configuration Release \
  build CODE_SIGN_IDENTITY="-" CODE_SIGNING_REQUIRED=NO
```

### Run tests

```bash
for t in tests/*/run.sh; do
  echo "==> $t"
  bash "$t"
done
```

---

## License & Trademarks

- **Source code:** Licensed under the **GNU General Public License v3.0 (`GPL-3.0-only`)** — see [LICENSE](LICENSE).
- **Trademarks & Brand Assets:** Copyright © 2026 Eric Rall · Rall Digital Design. The **GPL-3.0** license grants rights to the source code only and does not grant trademark rights. The names **jump hour** and **Rall Digital Design**, along with the official app icon (`Sources/AppIcon.icns`), remain reserved — forks or redistributed builds must use a distinct name and icon.
