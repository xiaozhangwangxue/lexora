import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

class LexoraAccountUser {
  const LexoraAccountUser({
    required this.userId,
    required this.nickname,
    required this.contact,
    required this.contactType,
    required this.createdAt,
  });

  final String userId;
  final String nickname;
  final String contact;
  final String contactType;
  final int createdAt;

  factory LexoraAccountUser.fromJson(Map<String, dynamic> json) =>
      LexoraAccountUser(
        userId: json['userId']?.toString() ?? '',
        nickname: json['nickname']?.toString() ?? '',
        contact: json['contact']?.toString() ?? '',
        contactType: json['contactType']?.toString() ?? 'email',
        createdAt: (json['createdAt'] as num?)?.toInt() ?? 0,
      );

  Map<String, dynamic> toJson() => {
    'userId': userId,
    'nickname': nickname,
    'contact': contact,
    'contactType': contactType,
    'createdAt': createdAt,
  };
}

class AccountSyncService extends ChangeNotifier {
  AccountSyncService._();

  static final AccountSyncService instance = AccountSyncService._();

  static const _sessionKey = 'lexora.account.session.v1';
  static const _deviceIdKey = 'lexora.sync.device_id.v1';
  static const _lastPullKey = 'lexora.sync.last_pull.v1';
  static const _apiHost = 'lexora.12323456.xyz';

  final http.Client _client = http.Client();
  String? _token;
  LexoraAccountUser? _user;
  String? _deviceId;
  int _onlinePeers = 0;
  bool _busy = false;
  String? _lastStatus;
  Timer? _pollTimer;
  bool _initialized = false;

  bool get isLoggedIn => _token != null && _user != null;
  LexoraAccountUser? get user => _user;
  int get onlinePeers => _onlinePeers;
  bool get busy => _busy;
  String? get lastStatus => _lastStatus;

  Future<void> initialize() async {
    if (_initialized) return;
    _initialized = true;
    final prefs = await SharedPreferences.getInstance();
    _deviceId = prefs.getString(_deviceIdKey);
    if (_deviceId == null || _deviceId!.isEmpty) {
      _deviceId =
          'app-${DateTime.now().microsecondsSinceEpoch}-${Platform.operatingSystem}';
      await prefs.setString(_deviceIdKey, _deviceId!);
    }
    final raw = prefs.getString(_sessionKey);
    if (raw != null && raw.isNotEmpty) {
      try {
        final map = jsonDecode(raw) as Map<String, dynamic>;
        final token = map['token']?.toString();
        final userMap = map['user'] as Map<String, dynamic>?;
        if (token != null && token.isNotEmpty && userMap != null) {
          _token = token;
          _user = LexoraAccountUser.fromJson(userMap);
          _startPolling();
        }
      } catch (_) {
        // Ignore corrupted session
      }
    }
    notifyListeners();
  }

  String get _deviceName => 'Lexora (${Platform.operatingSystem})';

  void _startPolling() {
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(const Duration(seconds: 20), (_) {
      unawaited(pullProgress(silent: true));
    });
  }

  Future<void> register({
    required String contact,
    required String nickname,
    required String password,
  }) async {
    await initialize();
    _busy = true;
    _lastStatus = null;
    notifyListeners();
    try {
      final response = await _client
          .post(
            Uri.https(_apiHost, '/api/auth/register'),
            headers: const {'content-type': 'application/json; charset=utf-8'},
            body: jsonEncode({
              'contact': contact.trim(),
              'nickname': nickname.trim(),
              'password': password,
            }),
          )
          .timeout(const Duration(seconds: 12));
      final data =
          jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
      if (response.statusCode != 201 && response.statusCode != 200) {
        throw Exception(data['error']?.toString() ?? '注册失败');
      }
      await _saveSession(
        data['token'].toString(),
        LexoraAccountUser.fromJson(data['user'] as Map<String, dynamic>),
      );
      _lastStatus = '注册成功，已开启服务器中转同步';
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  Future<void> login({
    required String account,
    required String password,
  }) async {
    await initialize();
    _busy = true;
    _lastStatus = null;
    notifyListeners();
    try {
      final response = await _client
          .post(
            Uri.https(_apiHost, '/api/auth/login'),
            headers: const {'content-type': 'application/json; charset=utf-8'},
            body: jsonEncode({
              'account': account.trim(),
              'password': password,
            }),
          )
          .timeout(const Duration(seconds: 12));
      final data =
          jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
      if (response.statusCode != 200) {
        throw Exception(data['error']?.toString() ?? '登录失败');
      }
      await _saveSession(
        data['token'].toString(),
        LexoraAccountUser.fromJson(data['user'] as Map<String, dynamic>),
      );
      _lastStatus = '登录成功，已开启服务器中转同步';
      unawaited(pullProgress(silent: true));
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  Future<void> logout() async {
    _pollTimer?.cancel();
    _token = null;
    _user = null;
    _onlinePeers = 0;
    _lastStatus = null;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_sessionKey);
    notifyListeners();
  }

  Future<void> _saveSession(String token, LexoraAccountUser user) async {
    _token = token;
    _user = user;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _sessionKey,
      jsonEncode({'token': token, 'user': user.toJson()}),
    );
    _startPolling();
  }

  /// Collects local learning progress & vocabulary preferences and relays them
  /// transiently through the server to other devices logged into the same account.
  /// R2 never stores any progress.
  Future<void> pushProgress({bool silent = false}) async {
    if (!isLoggedIn || _deviceId == null) return;
    if (!silent) {
      _busy = true;
      notifyListeners();
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      final progressSnapshot = <String, Object>{};
      for (final key in prefs.getKeys()) {
        if (key.startsWith('lexora.beta.') ||
            key.startsWith('lexora.vocabulary') ||
            key.startsWith('lexora.search.history')) {
          final val = prefs.get(key);
          if (val != null &&
              (val is String || val is int || val is bool || val is double)) {
            progressSnapshot[key] = val;
          } else if (val is List<String>) {
            progressSnapshot[key] = val;
          }
        }
      }
      final response = await _client
          .post(
            Uri.https(_apiHost, '/api/sync/push'),
            headers: {
              'content-type': 'application/json; charset=utf-8',
              'authorization': 'Bearer $_token',
            },
            body: jsonEncode({
              'deviceId': _deviceId,
              'deviceName': _deviceName,
              'payload': {
                'schema': 1,
                'updatedAt': DateTime.now().millisecondsSinceEpoch,
                'flutterPrefs': progressSnapshot,
              },
            }),
          )
          .timeout(const Duration(seconds: 12));
      if (response.statusCode == 401) {
        await logout();
        return;
      }
      final data =
          jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
      if (response.statusCode != 200) {
        throw Exception(data['error']?.toString() ?? '发送进度失败');
      }
      _onlinePeers = (data['onlinePeers'] as num?)?.toInt() ?? 0;
      if (!silent) {
        _lastStatus = '已通过服务器中转发送学习进度（在线其他设备：$_onlinePeers 台）';
      }
    } finally {
      if (!silent) {
        _busy = false;
      }
      notifyListeners();
    }
  }

  Future<int> pullProgress({bool silent = false}) async {
    if (!isLoggedIn || _deviceId == null) return 0;
    if (!silent) {
      _busy = true;
      notifyListeners();
    }
    var appliedCount = 0;
    try {
      final prefs = await SharedPreferences.getInstance();
      final since = prefs.getInt(_lastPullKey) ?? 0;
      final response = await _client
          .get(
            Uri.https(_apiHost, '/api/sync/pull', {
              'deviceId': _deviceId!,
              'deviceName': _deviceName,
              'since': '$since',
            }),
            headers: {'authorization': 'Bearer $_token'},
          )
          .timeout(const Duration(seconds: 12));
      if (response.statusCode == 401) {
        await logout();
        return 0;
      }
      if (response.statusCode != 200) return 0;
      final data =
          jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
      _onlinePeers = (data['onlinePeers'] as num?)?.toInt() ?? 0;
      final packets = (data['packets'] as List? ?? const [])
          .whereType<Map<String, dynamic>>()
          .toList(growable: false);
      if (packets.isNotEmpty) {
        final latest = packets.last;
        final payload = latest['payload'] as Map<String, dynamic>?;
        final flutterPrefs = payload?['flutterPrefs'] as Map<String, dynamic>?;
        if (flutterPrefs != null) {
          for (final entry in flutterPrefs.entries) {
            final v = entry.value;
            if (v is String) {
              await prefs.setString(entry.key, v);
              appliedCount++;
            } else if (v is int) {
              await prefs.setInt(entry.key, v);
              appliedCount++;
            } else if (v is bool) {
              await prefs.setBool(entry.key, v);
              appliedCount++;
            } else if (v is double) {
              await prefs.setDouble(entry.key, v);
              appliedCount++;
            } else if (v is List) {
              await prefs.setStringList(
                entry.key,
                v.map((e) => e.toString()).toList(growable: false),
              );
              appliedCount++;
            }
          }
        }
        final createdAt = (latest['createdAt'] as num?)?.toInt() ?? since;
        await prefs.setInt(_lastPullKey, createdAt);
        unawaited(
          _client.post(
            Uri.https(_apiHost, '/api/sync/ack'),
            headers: {
              'content-type': 'application/json; charset=utf-8',
              'authorization': 'Bearer $_token',
            },
            body: jsonEncode({
              'packetIds': packets
                  .map((p) => p['id']?.toString() ?? '')
                  .where((id) => id.isNotEmpty)
                  .toList(growable: false),
            }),
          ),
        );
        _lastStatus =
            '已接收来自「${latest['senderDeviceName'] ?? '其他设备'}」的学习进度（$appliedCount 项）';
      } else if (!silent) {
        _lastStatus = '当前已是最新进度（同账号在线其他设备：$_onlinePeers 台）';
      }
      return appliedCount;
    } catch (_) {
      return 0;
    } finally {
      if (!silent) {
        _busy = false;
      }
      notifyListeners();
    }
  }
}
