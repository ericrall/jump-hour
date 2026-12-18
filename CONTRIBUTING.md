# Contributing to jump hour

Thank you for your interest in **jump hour**!

## Building from source

Requirements: macOS 14+, Xcode 15+, and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```bash
brew install xcodegen
xcodegen generate
xcodebuild -project jump-hour.xcodeproj -scheme jump-hour -configuration Release build CODE_SIGN_IDENTITY="-" CODE_SIGNING_REQUIRED=NO
```

## Running the test suite

```bash
for t in tests/*/run.sh; do
  echo "==> $t"
  bash "$t"
done
```

## Contributor License Agreement

Because **jump hour** is distributed both as open-source software (under `GPL-3.0-only`) and as a free official build on the Apple App Store, by submitting a pull request to this repository you agree that Eric Rall / RALL DIGITAL LLC receives a perpetual, worldwide, non-exclusive, royalty-free copyright license to use, modify, and redistribute your contribution under both `GPL-3.0-only` and the App Store distribution terms for official **jump hour** releases.

For bug reports and feature suggestions, feel free to open an issue anytime.
