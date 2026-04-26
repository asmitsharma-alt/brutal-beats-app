<div align="center">
  <h1>🎸 Brutal Beats</h1>
  <p><strong>A bold, ultra-tactile, Neo-Brutalist local & streaming music player for Android.</strong></p>
  
  [![Flutter](https://img.shields.io/badge/Flutter-02569B?style=for-the-badge&logo=flutter&logoColor=white)](https://flutter.dev/)
  [![Dart](https://img.shields.io/badge/Dart-0175C2?style=for-the-badge&logo=dart&logoColor=white)](https://dart.dev/)
  [![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg?style=for-the-badge)](https://opensource.org/licenses/MIT)
</div>

---

## 🎵 Overview

**Brutal Beats** is a highly optimized, gesture-driven music player built with Flutter. Rejecting the modern trends of soft glassmorphism and minimal floating elements, this app fully embraces **Neo-Brutalism**. It features harsh 100% black drop shadows, thick borders, heavy typography, and vivid, eye-watering color palettes. 

It doesn't just look physical; it *feels* physical. Every action is tied to a custom haptic feedback engine, giving you raw, tactile responses when skipping tracks, favoriting songs, or navigating the app.

---

## ✨ Features

- **Neo-Brutalist UI**: Striking visuals featuring bold colors (Cyber Yellow, Neon Pink, Toxic Green) and hard geometric shadows.
- **Dual Source Library**: Play your high-res local files, or seamlessly stream and search via JioSaavn integration.
- **Buttery Smooth Performance**: Aggressive use of `RepaintBoundary`, state memoization, and `AnimatedSwitcher` ensures 60/120fps scrolling even with massive libraries.
- **Background Playback**: Full support for Android background audio services, lock screen controls, and media notifications.
- **Synced Lyrics Panel**: Read embedded lyrics with a smooth slide-over panel.

---

## 📖 How to Use (Detailed Guide)

Brutal Beats is designed to be completely navigated by physical feeling and gestures, minimizing the need to hunt for tiny buttons.

### 1. Initial Setup & Library Scanning
- Upon opening the app for the first time, you will be asked to grant **Storage Permissions**.
- To scan your music, tap the settings gear, navigate to **Folders**, and select the exact directory where your music is stored (e.g., `Downloads/Music`). 
- Tap the **Refresh** icon on the Home Screen to build your library.

### 2. The Home Screen
- **Source Tabs**: Toggle instantly between your **Local Library** and the **JioSaavn** streaming catalog.
- **Category Strip**: Filter your view instantly between *All*, *Favorites*, *Recent*, and grouped *Albums*.
- **Search Bar**: Live, as-you-type filtering of both local files and online streams.
- **Song Cards**: Tap any card to start playing. Tap the 🤍 heart icon on the card to quick-add it to your favorites.

### 3. The "Now Playing" Screen & Gestures
When you maximize the player, the interface relies entirely on screen-wide gestures:
- **Play / Pause**: Tap *once* anywhere on the main album art.
- **Add to Favorites**: **Double-tap** the album art rapidly. You will feel a strong haptic vibration and see a heart burst animation.
- **Skip Track**: **Swipe Left** or **Swipe Right** across the album art to navigate your queue.
- **Add to Playlist**: **Long-press** the album art to slide up the playlist management sheet.
- **Dismiss Player**: **Swipe Down** anywhere on the screen with velocity to minimize the player back into the bottom of the screen.

### 4. The Mini-Player
When minimized, the player sits at the bottom of your screen with an ultra-thin live progress strip.
- **Maximize**: Tap the mini-player once to bring up the full player.
- **Quick Skip**: Swipe left or right directly on the mini-player block to skip songs without maximizing.
- **Play/Pause**: Use the dedicated chunky play/pause button on the right side.

### 5. Lyrics
- Swipe **Up** from the bottom of the "Now Playing" screen to slide the Lyrics Panel over the album art.
- You can still use standard gestures (tap to pause, swipe to skip) while the lyrics panel is active!
- Tap the lyrics panel directly to dismiss it back down.

---

## 📸 Screenshots

<p float="left">
  <img src="screenshot/home%20screen.png" width="200" alt="Home Screen" />
  <img src="screenshot/playes%20page.png" width="200" alt="Player Screen" /> 
  <img src="screenshot/lyrics.png" width="200" alt="Lyrics Screen" />
</p>

---

## 🛠️ Tech Stack & Packages

- **Framework**: [Flutter](https://flutter.dev/)
- **State Management**: `provider` (Clean, scalable MVVM approach)
- **Audio Engine**: `just_audio` & `just_audio_background` (Robust gapless playback and background service integration)
- **Library Scanning**: `on_audio_query` (Lightning-fast local device media indexing)
- **Storage**: `shared_preferences` (Persistent local state)
- **Colors**: `palette_generator` (Dynamic theme extraction from album artwork)

---

## 🚀 Getting Started

### Prerequisites
- Flutter SDK (`>=3.11.1`)
- Android Studio / Android SDK
- A physical Android device or emulator with local MP3/FLAC files loaded.

### Installation

1. **Clone the repository**
   ```bash
   git clone https://github.com/asmitsharma-alt/brutal-beats-app.git
   cd brutal_beats_app
   ```

2. **Install Dependencies**
   ```bash
   flutter pub get
   ```

3. **Run the App**
   ```bash
   flutter run
   ```
   *Note: To test the local file scanning, ensure you run this on a real device or an emulator that has music files inside its storage!*

---

## 📦 Building for Production

To compile a highly optimized, release-ready APK for your Android device:

```bash
flutter build apk --release
```
The compiled APK will be located at:
`build/app/outputs/flutter-apk/app-release.apk`

---

## 🤝 Contributing

Contributions, issues, and feature requests are welcome! 
If you want to add a new feature, please ensure it aligns with the strict **Neo-Brutalist** design system (thick borders, no soft shadows, high contrast).

1. Fork the Project
2. Create your Feature Branch (`git checkout -b feature/AmazingFeature`)
3. Commit your Changes (`git commit -m 'Add some AmazingFeature'`)
4. Push to the Branch (`git push origin feature/AmazingFeature`)
5. Open a Pull Request

---

## 📄 License

Distributed under the MIT License. See `LICENSE` for more information.

---
<div align="center">
  <i>Made with loud music and lots of caffeine.</i>
</div>
