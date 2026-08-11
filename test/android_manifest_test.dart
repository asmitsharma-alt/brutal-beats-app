import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('audio service accepts Android Auto voice play searches', () {
    final manifest = File(
      'android/app/src/main/AndroidManifest.xml',
    ).readAsStringSync();
    final audioService = RegExp(
      r'<service\s+[^>]*android:name="com\.ryanheise\.audioservice\.AudioService"[^>]*>([\s\S]*?)</service>',
    ).firstMatch(manifest);

    expect(audioService, isNotNull);
    expect(
      audioService!.group(1),
      contains('android.media.action.MEDIA_PLAY_FROM_SEARCH'),
    );
  });

  test('Bluetooth output probing supports Android 11 and older', () {
    final manifest = File(
      'android/app/src/main/AndroidManifest.xml',
    ).readAsStringSync();

    expect(manifest, contains('android:name="android.permission.BLUETOOTH"'));
    expect(
      RegExp(
        r'<uses-permission\s+android:name="android\.permission\.BLUETOOTH"\s+android:maxSdkVersion="30"\s*/>',
      ).hasMatch(manifest),
      isTrue,
    );
  });

  test('Bluetooth output probing requests Android 12 runtime permission', () {
    final manifest = File(
      'android/app/src/main/AndroidManifest.xml',
    ).readAsStringSync();
    final activity = File(
      'android/app/src/main/kotlin/com/brutalbeats/brutal_beats/MainActivity.kt',
    ).readAsStringSync();

    expect(
      manifest,
      contains('android:name="android.permission.BLUETOOTH_CONNECT"'),
    );
    expect(activity, contains('ActivityCompat.requestPermissions('));
    expect(
      activity,
      contains('arrayOf(Manifest.permission.BLUETOOTH_CONNECT)'),
    );
    expect(activity, contains('override fun onRequestPermissionsResult('));
    expect(activity, contains('Build.VERSION.SDK_INT < Build.VERSION_CODES.S'));
    expect(
      activity,
      contains('bluetoothPermissionRequestAttempted = true'),
      reason: 'A denial must resume queries without repeatedly prompting.',
    );
  });

  test('release signing never silently falls back to the debug key', () {
    final buildScript = File('android/app/build.gradle.kts').readAsStringSync();

    expect(buildScript, isNot(contains('signingConfigs.getByName("debug")')));
    expect(buildScript, contains('BRUTAL_BEATS_STORE_FILE'));
    expect(buildScript, contains('BRUTAL_BEATS_STORE_PASSWORD'));
    expect(buildScript, contains('BRUTAL_BEATS_KEY_ALIAS'));
    expect(buildScript, contains('BRUTAL_BEATS_KEY_PASSWORD'));
    expect(
      buildScript,
      contains('signingConfig = signingConfigs.getByName("release")'),
    );
    expect(File('android/key.properties.example').existsSync(), isTrue);
  });
}
