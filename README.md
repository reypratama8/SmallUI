# Small UI

Small UI makes a Full HD external monitor show a bigger desktop, so text and windows look smaller, like a 4K screen.

It runs from the menu bar. Click the icon to turn it on or off, or press Control-Option-Command-0.

## Requirements

- macOS 13 or later
- A Full HD (1920×1080) or smaller external monitor. Larger monitors are left alone.

## Install

1. Download `Small UI.dmg` from the [latest release](https://github.com/reypratama8/SmallUI/releases/latest) and open it.
2. Drag Small UI to Applications, then open it from there.
3. macOS blocks it the first time. Go to System Settings > Privacy & Security, scroll down and click Open Anyway.

## Build

```bash
./build.sh
```

This creates `dist/Small UI.app` and `dist/Small UI.dmg`. Xcode command line tools are needed (`xcode-select --install`).

## Privacy

- Nothing leaves your Mac. The app makes no network connections.
- Settings are stored in your user preferences.
- The list of windows to put back after a restart is encrypted. The key is kept in your Keychain.
- Moving windows needs Accessibility permission (System Settings > Privacy & Security > Accessibility).

## Limits

- It uses a private macOS interface (`CGVirtualDisplay`), so a future macOS update could break it.
- It's not notarized, so macOS asks you to approve it the first time.

## Use at your own risk

Small UI is free, open-source software, provided "as is", without warranty of any kind (see [LICENSE](LICENSE)). By using it, you accept that:

- It moves other apps' windows and changes your monitor's setup. Save your work first. The authors are not responsible for lost work, windows, or other damage.
- It uses a private macOS interface that Apple does not support. A macOS update may break it at any time.
- It is not notarized by Apple. Only install it from a source you trust.

This is not legal advice. If you distribute or sell a copy, check the licence and your own obligations first.

## Licence

MIT. See [LICENSE](LICENSE).
