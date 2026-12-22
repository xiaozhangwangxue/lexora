import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:flutter/services.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app_version.dart';
import 'developer_log_service.dart';

typedef InstallerOpener = Future<bool> Function(File file);
typedef CacheDirectoryProvider = Future<Directory> Function();
typedef MacUpdateFinisher = Future<void> Function();
typedef MacInstallerPreparer = Future<void> Function(File file);
typedef ExternalUriLauncher = Future<bool> Function(Uri uri);

class UpdateDownload {
  const UpdateDownload({
    required this.urls,
    required this.filename,
    this.sha256,
    this.size,
  });

  final List<Uri> urls;
  final String filename;
  final String? sha256;
  final int? size;
}

class UpdateInfo {
  const UpdateInfo({
    required this.version,
    required this.download,
    required this.notesZh,
    required this.notesEn,
  });

  final String version;
  final UpdateDownload download;
  final List<String> notesZh;
  final List<String> notesEn;

  Uri get downloadUrl => download.urls.first;
}

class UpdateService {
  UpdateService({
    http.Client? client,
    Uri? manifestUri,
    List<Uri>? manifestUris,
    List<List<Uri>>? manifestGroups,
    String? platformKey,
    CacheDirectoryProvider? cacheDirectory,
    InstallerOpener? openInstaller,
    MacUpdateFinisher? finishMacUpdate,
    MacInstallerPreparer? prepareMacInstaller,
    ExternalUriLauncher? launchExternal,
    bool? isMacOS,
    String? currentVersion,
  }) : assert(
         [
               manifestUri != null,
               manifestUris != null,
               manifestGroups != null,
             ].where((value) => value).length <=
             1,
       ),
       _client = client ?? http.Client(),
       _currentVersion = currentVersion ?? appVersion,
       _manifestGroups =
           manifestGroups ??
           [
             manifestUris ??
                 (manifestUri == null
                     ? _defaultManifestGroupsFor(currentVersion ?? appVersion)
                           .first
                     : [manifestUri]),
             if (manifestUri == null && manifestUris == null)
               ..._defaultManifestGroupsFor(currentVersion ?? appVersion).skip(1),
           ],
       _platformKeyOverride = platformKey,
       _cacheDirectoryOverride = cacheDirectory,
       _openInstaller = openInstaller ?? _defaultOpenInstaller,
       _finishMacUpdate = finishMacUpdate ?? _defaultFinishMacUpdate,
       _prepareMacInstaller =
           prepareMacInstaller ?? _defaultPrepareMacInstaller,
       _launchExternal = launchExternal ?? _defaultLaunchExternal,
       _isMacOS = isMacOS ?? Platform.isMacOS {
    if (_manifestGroups.isEmpty ||
        _manifestGroups.any((group) => group.isEmpty)) {
      throw ArgumentError.value(
        manifestGroups ?? manifestUris,
        'manifestGroups',
        'must contain at least one non-empty source group',
      );
    }
  }

  static final List<Uri> _stableManifestUris = [
    Uri.parse('https://lexora.12323456.xyz/version.json'),
    Uri.parse(
      'https://lexora-official.xiaozhangwangxue.workers.dev/version.json',
    ),
    Uri.parse(
      'https://raw.githubusercontent.com/xiaozhangwangxue/lexora/main/public/version.json',
    ),
  ];
  static final List<Uri> _betaManifestUris = [
    Uri.parse('https://lexora.12323456.xyz/beta-version.json'),
    Uri.parse(
      'https://lexora-official.xiaozhangwangxue.workers.dev/beta-version.json',
    ),
    Uri.parse(
      'https://raw.githubusercontent.com/xiaozhangwangxue/lexora/main/public/beta-version.json',
    ),
  ];
  static List<List<Uri>> _defaultManifestGroupsFor(String version) =>
      version.contains('-')
      ? [_betaManifestUris, _stableManifestUris]
      : [_stableManifestUris];
  static const _cacheFolderName = 'lexora_update_installers';
  static const _nativeMacUpdate = MethodChannel('lexora/native-navigation');
  final http.Client _client;
  final String _currentVersion;
  final List<List<Uri>> _manifestGroups;
  final String? _platformKeyOverride;
  final CacheDirectoryProvider? _cacheDirectoryOverride;
  final InstallerOpener _openInstaller;
  final MacUpdateFinisher _finishMacUpdate;
  final MacInstallerPreparer _prepareMacInstaller;
  final ExternalUriLauncher _launchExternal;
  final bool _isMacOS;

  Future<UpdateInfo?> check() async {
    final stamp = DateTime.now().millisecondsSinceEpoch.toString();
    DeveloperLogService.instance.log(
      'update.check_started',
      data: {
        'manifests': _manifestGroups
            .expand((group) => group)
            .map((uri) => '${uri.host}${uri.path}')
            .toList(),
      },
    );
    UpdateInfo? bestUpdate;
    var successfulManifests = 0;
    var validManifests = 0;
    Object? lastError;
    for (final group in _manifestGroups) {
      http.Response? response;
      Uri? resolvedManifest;
      for (final manifest in group) {
        final uri = manifest.replace(queryParameters: {'t': stamp});
        try {
          final candidate = await _client
              .get(uri)
              .timeout(const Duration(seconds: 12));
          if (candidate.statusCode != 200) {
            lastError = HttpException(
              'Update server returned ${candidate.statusCode}.',
              uri: uri,
            );
            continue;
          }
          response = candidate;
          resolvedManifest = manifest;
          break;
        } catch (error) {
          lastError = error;
        }
      }
      if (response == null || resolvedManifest == null) continue;
      successfulManifests++;

      try {
        // R2 objects may not carry a charset. Decode bytes explicitly so
        // Chinese release notes never fall back to Latin-1.
        final json =
            jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
        final version = json['version'] as String? ?? '';
        if (version.isEmpty) {
          throw const FormatException('Update manifest has no version.');
        }
        validManifests++;
        if (!_isNewer(version, _currentVersion)) continue;
        final downloads =
            json['downloads'] as Map<String, dynamic>? ?? const {};
        final verifiedDownloads =
            json['verifiedDownloads'] as Map<String, dynamic>? ?? const {};
        final platform = _platformKeyOverride ?? _platformKey;
        final rawDownload = verifiedDownloads[platform] ?? downloads[platform];
        if (rawDownload == null) {
          throw const FormatException(
            'No installer is available for this platform.',
          );
        }
        final notes =
            json['inAppReleaseNotes'] as Map<String, dynamic>? ??
            json['releaseNotes'] as Map<String, dynamic>? ??
            const {};
        final info = UpdateInfo(
          version: version,
          download: _parseDownload(rawDownload, resolvedManifest),
          notesZh: _stringList(notes['zh']),
          notesEn: _stringList(notes['en']),
        );
        if (bestUpdate == null ||
            _compareVersions(info.version, bestUpdate.version) > 0) {
          bestUpdate = info;
        }
      } catch (error) {
        lastError = error;
      }
    }
    if (successfulManifests == 0) {
      throw HttpException(
        'All update manifests failed. ${lastError ?? ''}'.trim(),
      );
    }
    if (validManifests == 0) {
      throw FormatException(
        'All update manifests were invalid. ${lastError ?? ''}'.trim(),
      );
    }
    if (bestUpdate == null) {
      DeveloperLogService.instance.log(
        'update.up_to_date',
        data: {'current': _currentVersion},
      );
      return null;
    }
    DeveloperLogService.instance.log(
      'update.available',
      data: {
        'current': _currentVersion,
        'available': bestUpdate.version,
        'filename': bestUpdate.download.filename,
        'sources': bestUpdate.download.urls.map((uri) => uri.host).toList(),
      },
    );
    return bestUpdate;
  }

  Future<void> downloadAndLaunch(
    UpdateInfo info, {
    required void Function(double?) onProgress,
  }) async {
    try {
      DeveloperLogService.instance.log(
        'update.download_started',
        data: {'version': info.version, 'filename': info.download.filename},
      );
      final file = await _downloadValidated(info.download, onProgress);
      DeveloperLogService.instance.log(
        'update.download_validated',
        data: {'path': file.path, 'bytes': await file.length()},
      );
      if (_isMacOS) {
        try {
          await _prepareMacInstaller(file);
        } catch (error, stack) {
          // macOS may attach a quarantine attribute while the sandbox denies
          // rewriting that same attribute. The DMG is already integrity-
          // checked above, so preparation is an optional compatibility hint
          // and must never prevent Launch Services from opening the installer.
          DeveloperLogService.instance.log(
            'update.mac_prepare_skipped',
            data: {'path': file.path},
            error: error,
            stackTrace: stack,
          );
        }
      }
      if (!await _openInstaller(file)) {
        throw FileSystemException(
          'The system installer could not be opened.',
          file.path,
        );
      }
      DeveloperLogService.instance.log(
        'update.installer_opened',
        data: {'path': file.path, 'platform': _platformKey},
      );
      if (_isMacOS) await _finishMacUpdate();
    } catch (error, stack) {
      DeveloperLogService.instance.log(
        'update.failed',
        data: {'version': info.version, 'filename': info.download.filename},
        error: error,
        stackTrace: stack,
      );
      await DeveloperLogService.instance.flush();
      rethrow;
    }
  }

  /// Uses a normal browser download on macOS so Gatekeeper sees the same
  /// user-approved file that it receives from Safari or Chrome.
  Future<void> openMacDownloadPageAndQuit(UpdateInfo info) async {
    if (!_isMacOS) {
      throw UnsupportedError('The browser update flow is macOS-only.');
    }
    final downloadPage = info.download.urls.first;
    DeveloperLogService.instance.log(
      'update.mac_browser_download',
      data: {'version': info.version, 'url': downloadPage.toString()},
    );
    if (!await _launchExternal(downloadPage)) {
      throw const FileSystemException(
        'The official download page could not be opened.',
      );
    }
    await _finishMacUpdate();
  }

  Future<File> _downloadValidated(
    UpdateDownload download,
    void Function(double?) onProgress,
  ) async {
    Object? lastError;
    for (var attempt = 0; attempt < 2; attempt++) {
      for (final url in download.urls) {
        try {
          DeveloperLogService.instance.log(
            'update.source_attempt',
            data: {'attempt': attempt + 1, 'host': url.host, 'path': url.path},
          );
          return await _downloadFrom(url, download, onProgress);
        } catch (error, stack) {
          lastError = error;
          DeveloperLogService.instance.log(
            'update.source_failed',
            data: {'attempt': attempt + 1, 'host': url.host},
            error: error,
            stackTrace: stack,
          );
          onProgress(0);
        }
      }
    }
    throw HttpException(
      'All verified download sources failed. ${lastError ?? ''}'.trim(),
    );
  }

  Future<File> _downloadFrom(
    Uri url,
    UpdateDownload download,
    void Function(double?) onProgress,
  ) async {
    // Keep the HTTP client's normal User-Agent. A custom updater agent was
    // classified as automated traffic by the site's Cloudflare rules even
    // though the manifest request from the same device was allowed.
    final request = http.Request('GET', url)
      ..headers['accept'] = 'application/octet-stream';
    final response = await _client
        .send(request)
        .timeout(const Duration(seconds: 35));
    if (response.statusCode != 200) {
      await response.stream.drain<void>();
      throw HttpException(
        'Installer source returned ${response.statusCode}.',
        uri: url,
      );
    }

    final cache = await _cacheDirectory();
    final stamp = DateTime.now().microsecondsSinceEpoch;
    final finalFile = File('${cache.path}/$stamp-${download.filename}');
    final partial = File('${finalFile.path}.part');
    final sink = partial.openWrite();
    final responseTotal = response.contentLength;
    var received = 0;
    try {
      await for (final chunk in response.stream.timeout(
        const Duration(seconds: 35),
      )) {
        sink.add(chunk);
        received += chunk.length;
        final total = download.size ?? responseTotal;
        onProgress(total == null || total <= 0 ? null : received / total);
      }
      await sink.flush();
      await sink.close();
      if (responseTotal != null && received != responseTotal) {
        throw const FormatException('The installer download was incomplete.');
      }
      if (download.size != null && received != download.size) {
        throw const FormatException(
          'The installer size did not match the release.',
        );
      }
      await _verifyFile(partial, download);
      onProgress(1);
      return await partial.rename(finalFile.path);
    } catch (_) {
      await sink.close();
      if (await partial.exists()) await partial.delete();
      rethrow;
    }
  }

  Future<void> _verifyFile(File file, UpdateDownload download) async {
    final expectedHash = download.sha256?.toLowerCase().replaceFirst(
      RegExp(r'^sha256:'),
      '',
    );
    if (expectedHash != null && expectedHash.isNotEmpty) {
      final actualHash = (await sha256.bind(file.openRead()).first).toString();
      if (actualHash != expectedHash) {
        throw const FormatException('The installer integrity check failed.');
      }
    }
    await _verifyContainer(file, download.filename.toLowerCase());
  }

  static Future<void> _verifyContainer(File file, String filename) async {
    final length = await file.length();
    if (length < 4) {
      throw const FormatException('The installer file is invalid.');
    }
    final reader = await file.open();
    try {
      final head = await reader.read(4);
      bool matches(List<int> signature) {
        if (head.length < signature.length) return false;
        for (var index = 0; index < signature.length; index++) {
          if (head[index] != signature[index]) return false;
        }
        return true;
      }

      if ((filename.endsWith('.apk') ||
              filename.endsWith('.ipa') ||
              filename.endsWith('.zip')) &&
          !(matches(const [0x50, 0x4b, 0x03, 0x04]) ||
              matches(const [0x50, 0x4b, 0x05, 0x06]) ||
              matches(const [0x50, 0x4b, 0x07, 0x08]))) {
        throw const FormatException('The downloaded ZIP/APK is invalid.');
      }
      if (filename.endsWith('.exe') && !matches(const [0x4d, 0x5a])) {
        throw const FormatException(
          'The downloaded Windows installer is invalid.',
        );
      }
      if (filename.endsWith('.tar.gz') && !matches(const [0x1f, 0x8b])) {
        throw const FormatException('The downloaded Linux archive is invalid.');
      }
      if (filename.endsWith('.dmg')) {
        if (length < 512) {
          throw const FormatException('The downloaded DMG is invalid.');
        }
        await reader.setPosition(length - 512);
        final trailer = await reader.read(4);
        if (ascii.decode(trailer, allowInvalid: true) != 'koly') {
          throw const FormatException('The downloaded DMG is invalid.');
        }
      }
    } finally {
      await reader.close();
    }
  }

  UpdateDownload _parseDownload(dynamic raw, Uri manifestUri) {
    if (raw is String && raw.isNotEmpty) {
      final uri = manifestUri.resolve(raw);
      return UpdateDownload(urls: [uri], filename: uri.pathSegments.last);
    }
    if (raw is! Map<String, dynamic>) {
      throw const FormatException('The update download entry is invalid.');
    }
    final rawSources = raw['sources'];
    final urls = <Uri>[];
    if (rawSources is List) {
      for (final source in rawSources.whereType<String>()) {
        if (source.isNotEmpty) {
          urls.add(manifestUri.resolve(source));
        }
      }
    }
    final rawUrl = raw['url'];
    if (urls.isEmpty && rawUrl is String && rawUrl.isNotEmpty) {
      urls.add(manifestUri.resolve(rawUrl));
    }
    if (urls.isEmpty) {
      throw const FormatException('The update has no usable download source.');
    }
    final filename = raw['filename'] as String? ?? urls.first.pathSegments.last;
    return UpdateDownload(
      urls: urls,
      filename: filename,
      sha256: raw['sha256'] as String?,
      size: (raw['size'] as num?)?.toInt(),
    );
  }

  static Future<void> cleanupCachedInstallers() async {
    try {
      final base = await getTemporaryDirectory();
      final directory = Directory('${base.path}/$_cacheFolderName');
      if (!await directory.exists()) return;
      await for (final entity in directory.list()) {
        if (entity is File) await entity.delete();
      }
    } catch (_) {
      // Cache cleanup is best-effort and must never block app startup.
    }
  }

  static Future<int> cachedInstallerBytes() async {
    try {
      final base = await getTemporaryDirectory();
      final directory = Directory('${base.path}/$_cacheFolderName');
      if (!await directory.exists()) return 0;
      var bytes = 0;
      await for (final entity in directory.list()) {
        if (entity is File) bytes += await entity.length();
      }
      return bytes;
    } catch (_) {
      return 0;
    }
  }

  Future<Directory> _cacheDirectory() async {
    if (_cacheDirectoryOverride != null) return _cacheDirectoryOverride();
    final base = await getTemporaryDirectory();
    final directory = Directory('${base.path}/$_cacheFolderName');
    await directory.create(recursive: true);
    return directory;
  }

  static Future<bool> _defaultOpenInstaller(File file) async {
    if (Platform.isMacOS) {
      try {
        return await _nativeMacUpdate.invokeMethod<bool>(
              'openMacInstaller',
              file.path,
            ) ??
            false;
      } catch (_) {
        // Fall through to the cross-platform opener.
      }
    }
    final result = await OpenFilex.open(file.path);
    return result.type == ResultType.done;
  }

  static Future<bool> _defaultLaunchExternal(Uri uri) =>
      launchUrl(uri, mode: LaunchMode.externalApplication);

  static Future<void> _defaultPrepareMacInstaller(File file) async {
    // Files created by a sandboxed app are tagged with quarantine flag 0x02
    // ("created without user consent"). macOS then denies the copied app with
    // a generic "can't be opened" error before Gatekeeper can offer Open
    // Anyway. The update button is an explicit user action, so replace that
    // flag with the normal user-approved download quarantine value.
    // A sandboxed app cannot reliably launch /usr/bin/xattr. The native
    // runner performs setxattr(2) inside the already-authorized process.
    await _nativeMacUpdate.invokeMethod<void>('prepareMacInstaller', file.path);
  }

  static Future<void> _defaultFinishMacUpdate() async {
    try {
      await Future<void>.delayed(const Duration(milliseconds: 700));
      final opened = await launchUrl(
        Uri.parse(
          'x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension',
        ),
        mode: LaunchMode.externalApplication,
      );
      if (!opened) {
        await launchUrl(
          Uri.parse(
            'x-apple.systempreferences:com.apple.preference.security?General',
          ),
          mode: LaunchMode.externalApplication,
        );
      }
      await Future<void>.delayed(const Duration(milliseconds: 900));
    } finally {
      // Opening System Settings is best-effort; it must never prevent the old
      // app from terminating after the installer is ready.
      exit(0);
    }
  }

  static String get _platformKey {
    if (Platform.isAndroid) return 'android';
    if (Platform.isIOS) return 'ios';
    if (Platform.isMacOS) return 'macos';
    if (Platform.isWindows) return 'windows';
    if (Platform.isLinux) return 'linux';
    throw UnsupportedError('Updates are not supported on this platform.');
  }

  static List<String> _stringList(dynamic value) =>
      value is List ? value.whereType<String>().toList() : const [];

  static bool _isNewer(String candidate, String current) {
    return _compareVersions(candidate, current) > 0;
  }

  static int _compareVersions(String left, String right) {
    ({List<int> core, List<String> prerelease}) parse(String value) {
      final match = RegExp(
        r'^v?(\d+)\.(\d+)\.(\d+)(?:-([0-9A-Za-z.-]+))?',
      ).firstMatch(value.trim());
      if (match == null) return (core: const [0, 0, 0], prerelease: const []);
      return (
        core: [
          int.parse(match.group(1)!),
          int.parse(match.group(2)!),
          int.parse(match.group(3)!),
        ],
        prerelease: match.group(4)?.split('.') ?? const [],
      );
    }

    final a = parse(left);
    final b = parse(right);
    for (var index = 0; index < 3; index++) {
      if (a.core[index] != b.core[index]) {
        return a.core[index].compareTo(b.core[index]);
      }
    }
    if (a.prerelease.isEmpty && b.prerelease.isEmpty) return 0;
    if (a.prerelease.isEmpty) return 1;
    if (b.prerelease.isEmpty) return -1;
    final count = a.prerelease.length > b.prerelease.length
        ? a.prerelease.length
        : b.prerelease.length;
    for (var index = 0; index < count; index++) {
      if (index >= a.prerelease.length) return -1;
      if (index >= b.prerelease.length) return 1;
      final aPart = a.prerelease[index];
      final bPart = b.prerelease[index];
      final aNumber = int.tryParse(aPart);
      final bNumber = int.tryParse(bPart);
      if (aNumber != null && bNumber != null && aNumber != bNumber) {
        return aNumber.compareTo(bNumber);
      }
      if (aNumber != null && bNumber == null) return -1;
      if (aNumber == null && bNumber != null) return 1;
      final lexical = aPart.compareTo(bPart);
      if (lexical != 0) return lexical;
    }
    return 0;
  }
}
