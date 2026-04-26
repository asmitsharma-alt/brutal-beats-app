import 'dart:async';

import 'package:flutter/services.dart';

import '../models/audio_file_info.dart';
import '../models/output_device_info.dart';

class AudioInfoService {
  AudioInfoService({MethodChannel? methodChannel, EventChannel? eventChannel})
    : _methodChannel =
          methodChannel ??
          const MethodChannel('com.brutalbeats.brutal_beats/audio_info'),
      _eventChannel =
          eventChannel ??
          const EventChannel(
            'com.brutalbeats.brutal_beats/audio_output_events',
          );

  final MethodChannel _methodChannel;
  final EventChannel _eventChannel;

  Stream<OutputDeviceInfo?>? _outputDeviceInfoStream;

  Future<AudioFileInfo?> getAudioFileInfo(String source) async {
    if (source.trim().isEmpty) return null;
    final response = await _methodChannel.invokeMethod<Map<dynamic, dynamic>>(
      'getAudioFileInfo',
      {'filePath': source},
    );
    if (response == null) return null;
    return AudioFileInfo.fromMap(response);
  }

  Future<OutputDeviceInfo?> getOutputDeviceInfo() async {
    final response = await _methodChannel.invokeMethod<Map<dynamic, dynamic>>(
      'getOutputDeviceInfo',
    );
    if (response == null) return null;
    return OutputDeviceInfo.fromMap(response);
  }

  Future<bool> isHiResOutputSupported() async {
    return await _methodChannel.invokeMethod<bool>('isHiResOutputSupported') ??
        false;
  }

  Stream<OutputDeviceInfo?> get outputDeviceInfoStream {
    return _outputDeviceInfoStream ??= _eventChannel
        .receiveBroadcastStream()
        .map((event) {
          if (event is Map) return OutputDeviceInfo.fromMap(event);
          return null;
        })
        .handleError((Object _) => null);
  }
}
