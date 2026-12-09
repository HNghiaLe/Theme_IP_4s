# LockMusicCard18

Standalone iOS 18 frosted glass Now Playing music card extracted from LockMusic18 for stock iOS 6.1.3 Lock Screen (iPhone 4S `armv7`, `320x480pt`, 60fps optimized).

## Features
- **Frosted Glass Now Playing Card**: 1:1 aligned blurred lockscreen wallpaper backdrop (`vImageBoxConvolve_ARGB8888`), album artwork thumbnail with subtle tint veil, live 6-bar animated waveform, interactive pill scrubber, Play/Pause/Prev/Next controls, and AirPlay / inline volume slider.
- **Tap-to-Expand Album Art Mode**: Tap the small artwork on the card to expand into a centered full-screen blurred album art view (`0.48s` / `0.44s` smooth animation), keeping track transitions cross-dissolved cleanly. Tap anywhere on the backdrop to collapse.
- **Stock Lock Screen Friendly**: Leaves the stock iOS 6 Status Bar, Clock (`SBAwayDateView`), Slide-to-Unlock bar (`SBAwayLockBar`), Charging view, Passcode view, and Notifications untouched. Compact `296x114pt` card sits cleanly right above the Slide-to-Unlock bar (keeping notifications above the card), and hides the giant stock `SBNowPlayingArtView` & double-tap clock replacement controls.
- **Double-Tap Home**: Double-tapping the Home button on the Lock Screen brings up or bounces the Music Card.

## Build (GitHub Actions / Theos)
- `TARGET = iphone:clang:10.3:6.0`
- `ARCHS = armv7`
- `THEOS_PACKAGE_COMPRESS = gzip`
