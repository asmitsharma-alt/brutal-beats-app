# Brutal Beats

<p align="center">
  <img src="assets/icon/app_icon_store_512.png" width="140" alt="Brutal Beats logo" />
</p>

Brutal Beats is a bold Neo-Brutalist music player for Android. It plays local audio files, supports background playback, shows lyrics, and can search online music through a JioSaavn-compatible API.

## Download

Download the latest APK from the releases page:

```text
https://github.com/kushsneha/brutal-beats/releases/latest
```

Install the APK on an Android phone, then allow music/storage permissions when the app opens.

## Screenshots

<p float="left">
  <img src="screenshot/home%20screen.png" width="220" alt="Home screen" />
  <img src="screenshot/playes%20page.png" width="220" alt="Player screen" />
  <img src="screenshot/lyrics.png" width="220" alt="Lyrics screen" />
</p>

## Features

- Local music library scanning.
- JioSaavn search and streaming support.
- Full-screen Now Playing view with gesture controls.
- Mini player with quick play/pause and swipe-to-skip.
- Favorites and playlist actions.
- Lyrics panel.
- Background playback with Android media controls.
- Gapless queue playback with optional 2–8 second crossfade.
- Stop-after-current playback control.
- Smart playlists for recently added, most played, never played, and folders.
- Per-song play counts and listening statistics.
- Android Auto browsing, queue control, and voice search.
- Versioned backup and restore for playlists, history, statistics, and settings.
- High-contrast Neo-Brutalist visual style.

## How to Use

### First Launch

1. Open Brutal Beats.
2. Grant audio/music permission when Android asks.
3. Go to **Settings**.
4. Open **Folders**.
5. Select the folder where your songs are stored.
6. Return to Home and tap refresh to scan your library.

### Home Screen

- Use the top source switcher to choose local songs or JioSaavn search.
- Use category filters to view all songs, favorites, recent songs, or albums.
- Use search to find local tracks or online tracks.
- Tap any song card to start playback.
- Tap the heart button on a song card to add or remove a favorite.

### Player Screen

- Tap album art once to play or pause.
- Double-tap album art to favorite the current song.
- Swipe left or right on album art to skip.
- Long-press album art to open playlist actions.
- Swipe down to minimize the player.

### Mini Player

- Tap the mini player to reopen Now Playing.
- Swipe left or right on the mini player to skip tracks.
- Use the play/pause button for quick control.

### Lyrics

- Swipe up from Now Playing to open lyrics.
- Tap the lyrics panel to close it.

## Build From Source

### Requirements

- Flutter SDK `>=3.8.1`
- Android SDK
- Java 17
- Android device or emulator

### Download Source

```bash
git clone https://github.com/kushsneha/brutal-beats.git
cd brutal-beats
```

### Install Packages

```bash
flutter pub get
```

### Run Debug Build

```bash
flutter run
```

### Build Release APK

Release builds never fall back to Android's debug signing key. Before building
an installable release, copy the signing template and fill in every value:

```bash
cp android/key.properties.example android/key.properties
```

`storeFile` is resolved relative to the `android/` directory. Keep both the
keystore and `key.properties` private; they are ignored by Git. CI can provide
the same configuration with these environment variables instead:

- `BRUTAL_BEATS_STORE_FILE`
- `BRUTAL_BEATS_STORE_PASSWORD`
- `BRUTAL_BEATS_KEY_ALIAS`
- `BRUTAL_BEATS_KEY_PASSWORD`

All four values are required. A partial configuration fails immediately. With
no signing configuration, Gradle may compile an unsigned release artifact, but
that artifact cannot be installed or published as a signed app.

```bash
flutter build apk --release
```

The APK is created here:

```text
build/app/outputs/flutter-apk/app-release.apk
```

### Install Release APK With ADB

```bash
adb install -r build/app/outputs/flutter-apk/app-release.apk
```

## Project Structure

```text
lib/        Flutter app source
android/    Android project files
assets/     App icon assets
screenshot/ README screenshots
test/       Tests
tool/       Utility scripts
```

## API Credit

Online music search is powered through a JioSaavn-compatible API approach based on:

```text
https://github.com/sumitkolhe/jiosaavn-api.git
```

## Release

The first release includes:

- Release APK.
- App logo asset.
- Source archive from GitHub.

## License

Distributed under the MIT License.
