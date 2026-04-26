import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/audio_display_settings.dart';
import '../models/playback_snapshot.dart';
import '../models/playlist_model.dart';
import '../models/song_model.dart';

class StorageService {
  static const _favoritesKey = 'favorites';
  static const _recentKey = 'recently_played';
  static const _playlistsKey = 'playlists';
  static const _darkModeKey = 'dark_mode';
  static const _accentIndexKey = 'accent_index';
  static const _shuffleDefaultKey = 'shuffle_default';
  static const _musicFoldersKey = 'music_folders';
  static const _playbackSnapshotKey = 'playback_snapshot';
  static const _audioDisplaySettingsKey = 'audio_display_settings';
  static const _hasSeenOnboardingKey = 'has_seen_onboarding';
  static const _savedSongsKey = 'saved_song_snapshots';

  Future<Set<String>> loadFavorites() async {
    final prefs = await SharedPreferences.getInstance();
    return (prefs.getStringList(_favoritesKey) ?? []).toSet();
  }

  Future<void> saveFavorites(Set<String> ids) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_favoritesKey, ids.toList());
  }

  Future<List<String>> loadRecentlyPlayed() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getStringList(_recentKey) ?? [];
  }

  Future<void> saveRecentlyPlayed(List<String> ids) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_recentKey, ids);
  }

  Future<List<PlaylistModel>> loadPlaylists() async {
    final prefs = await SharedPreferences.getInstance();
    final payload = prefs.getString(_playlistsKey);
    if (payload == null || payload.isEmpty) return [];
    final raw = jsonDecode(payload) as List<dynamic>;
    return raw
        .map((item) => PlaylistModel.fromJson(item as Map<String, dynamic>))
        .toList();
  }

  Future<void> savePlaylists(List<PlaylistModel> playlists) async {
    final prefs = await SharedPreferences.getInstance();
    final payload = jsonEncode(playlists.map((item) => item.toJson()).toList());
    await prefs.setString(_playlistsKey, payload);
  }

  Future<Map<String, BrutalSong>> loadSavedSongs() async {
    final prefs = await SharedPreferences.getInstance();
    final payload = prefs.getString(_savedSongsKey);
    if (payload == null || payload.isEmpty) return {};
    final raw = jsonDecode(payload);
    if (raw is! Map<String, dynamic>) return {};
    return raw.map(
      (key, value) =>
          MapEntry(key, BrutalSong.fromJson(value as Map<String, dynamic>)),
    );
  }

  Future<void> saveSavedSongs(Map<String, BrutalSong> songs) async {
    final prefs = await SharedPreferences.getInstance();
    final payload = jsonEncode({
      for (final entry in songs.entries) entry.key: entry.value.toJson(),
    });
    await prefs.setString(_savedSongsKey, payload);
  }

  Future<bool> loadDarkMode() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_darkModeKey) ?? false;
  }

  Future<void> saveDarkMode(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_darkModeKey, value);
  }

  Future<int> loadAccentIndex() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt(_accentIndexKey) ?? 0;
  }

  Future<void> saveAccentIndex(int value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_accentIndexKey, value);
  }

  Future<bool> loadShuffleDefault() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_shuffleDefaultKey) ?? false;
  }

  Future<void> saveShuffleDefault(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_shuffleDefaultKey, value);
  }

  Future<List<String>> loadMusicFolders() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getStringList(_musicFoldersKey) ?? [];
  }

  Future<void> saveMusicFolders(List<String> paths) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_musicFoldersKey, paths);
  }

  Future<PlaybackSnapshot?> loadPlaybackSnapshot() async {
    final prefs = await SharedPreferences.getInstance();
    final payload = prefs.getString(_playbackSnapshotKey);
    if (payload == null || payload.isEmpty) return null;
    final raw = jsonDecode(payload);
    if (raw is! Map<String, dynamic>) return null;
    return PlaybackSnapshot.fromJson(raw);
  }

  Future<void> savePlaybackSnapshot(PlaybackSnapshot snapshot) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_playbackSnapshotKey, jsonEncode(snapshot.toJson()));
  }

  Future<void> clearPlaybackSnapshot() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_playbackSnapshotKey);
  }

  Future<AudioDisplaySettings> loadAudioDisplaySettings() async {
    final prefs = await SharedPreferences.getInstance();
    final payload = prefs.getString(_audioDisplaySettingsKey);
    if (payload == null || payload.isEmpty) {
      return const AudioDisplaySettings();
    }
    final raw = jsonDecode(payload);
    if (raw is! Map<String, dynamic>) return const AudioDisplaySettings();
    return AudioDisplaySettings.fromJson(raw);
  }

  Future<void> saveAudioDisplaySettings(AudioDisplaySettings settings) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _audioDisplaySettingsKey,
      jsonEncode(settings.toJson()),
    );
  }

  Future<bool> loadHasSeenOnboarding() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_hasSeenOnboardingKey) ?? false;
  }

  Future<void> saveHasSeenOnboarding(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_hasSeenOnboardingKey, value);
  }
}
