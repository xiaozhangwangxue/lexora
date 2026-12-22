import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../models/learning_models.dart';

/// Real human pronunciation audio service with local disk caching and automatic
/// offline fallback to system TTS (`flutter_tts`).
class BetaSpeechService {
  BetaSpeechService._();

  static final instance = BetaSpeechService._();
  static const _audioChannel = MethodChannel('lexora/audio-player');
  final FlutterTts _tts = FlutterTts();
  final http.Client _http = http.Client();
  final Set<String> _prefetchInFlight = {};
  int _playGeneration = 0;
  bool _configured = false;

  /// Builds the Youdao studio human-voice pronunciation URL (fast in China
  /// Mainland, supports both US type=2 and UK type=1).
  static Uri humanAudioUri(String text, PreferredAccent accent) {
    final type = accent == PreferredAccent.uk ? '1' : '2';
    return Uri.https('dict.youdao.com', '/dictvoice', {
      'audio': text.trim(),
      'type': type,
    });
  }

  Future<File?> _resolveCachedHumanAudio(
    String text, {
    required PreferredAccent accent,
    String? preferredAudioUrl,
  }) async {
    final clean = text.trim();
    if (clean.isEmpty) return null;
    try {
      final tempDir = await getTemporaryDirectory();
      final cacheDir = Directory('${tempDir.path}/lexora_human_audio');
      if (!await cacheDir.exists()) {
        await cacheDir.create(recursive: true);
      }
      final key = sha1
          .convert(utf8.encode('${accent.name}:${clean.toLowerCase()}'))
          .toString();
      final file = File('${cacheDir.path}/$key.mp3');
      if (await file.exists() && await file.length() > 512) {
        return file;
      }

      final candidates = <Uri>[
        if (preferredAudioUrl != null &&
            preferredAudioUrl.trim().startsWith('http'))
          Uri.parse(preferredAudioUrl.trim()),
        humanAudioUri(clean, accent),
      ];

      for (final uri in candidates) {
        try {
          final response = await _http
              .get(uri, headers: const {'Accept': 'audio/mpeg,audio/*;q=0.9'})
              .timeout(const Duration(milliseconds: 3500));
          final contentType =
              (response.headers['content-type'] ?? '').toLowerCase();
          final looksLikeAudio =
              contentType.startsWith('audio/') ||
              contentType.contains('octet-stream') ||
              contentType.isEmpty;
          if (response.statusCode == 200 &&
              looksLikeAudio &&
              response.bodyBytes.length > 512) {
            final tmp = File('${file.path}.part');
            try {
              await tmp.writeAsBytes(response.bodyBytes, flush: true);
              await tmp.rename(file.path);
              return file;
            } catch (_) {
              if (await tmp.exists()) {
                await tmp.delete().catchError((_) => tmp);
              }
            }
          }
        } catch (_) {
          // Try next human-audio candidate.
        }
      }
    } catch (_) {
      // Cache or network unavailable; caller will fall back to system TTS.
    }
    return null;
  }

  Future<void> prefetch(
    String text, {
    required PreferredAccent accent,
    String? preferredAudioUrl,
  }) async {
    final key = '${accent.name}:${text.trim().toLowerCase()}';
    if (text.trim().isEmpty || !_prefetchInFlight.add(key)) return;
    try {
      await _resolveCachedHumanAudio(
        text,
        accent: accent,
        preferredAudioUrl: preferredAudioUrl,
      );
    } finally {
      _prefetchInFlight.remove(key);
    }
  }

  Future<void> speak(
    String text, {
    required PreferredAccent accent,
    required double rate,
    String? preferredAudioUrl,
  }) async {
    if (text.trim().isEmpty) throw StateError('没有可朗读的内容');
    final generation = ++_playGeneration;
    await stop(invalidateGeneration: false);

    // 1. Try real human pronunciation audio via native audio player.
    if (Platform.isMacOS || Platform.isIOS || Platform.isAndroid) {
      final audioFile = await _resolveCachedHumanAudio(
        text,
        accent: accent,
        preferredAudioUrl: preferredAudioUrl,
      );
      if (generation != _playGeneration) return;
      if (audioFile != null) {
        try {
          await _audioChannel.invokeMethod<bool>('playFile', {
            'path': audioFile.path,
            'rate': rate.clamp(0.6, 1.6),
          });
          return;
        } on MissingPluginException {
          // Channel not registered (e.g. unit test); fall through to TTS.
        } on PlatformException {
          // Native player failed; fall through to TTS.
        }
      }
    }

    if (generation != _playGeneration) return;
    // 2. Offline / fallback path: system TTS.
    if (!_configured) {
      await _tts.awaitSpeakCompletion(true);
      _configured = true;
    }
    await _tts.setLanguage(accent == PreferredAccent.uk ? 'en-GB' : 'en-US');
    await _tts.setSpeechRate((rate / 2).clamp(.3, .65));
    final result = await _tts.speak(text);
    if (result != 1) throw StateError('系统语音暂时无法播放');
  }

  Future<void> stop({bool invalidateGeneration = true}) async {
    if (invalidateGeneration) _playGeneration++;
    if (Platform.isMacOS || Platform.isIOS || Platform.isAndroid) {
      try {
        await _audioChannel.invokeMethod<void>('stop');
      } catch (_) {
        // Ignore if channel is unavailable.
      }
    }
    try {
      await _tts.stop();
    } catch (_) {
      // Speech failures never block the learning flow.
    }
  }
}
