import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:fluent_ui/fluent_ui.dart' as fluent;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app_version.dart';
import '../l10n/app_localizations.dart';
import '../models/word_entry.dart';
import '../services/generation_progress.dart';
import '../services/document_export_service.dart';
import '../services/developer_log_service.dart';
import '../services/haptic_service.dart';
import '../services/history_service.dart';
import '../services/notification_service.dart';
import '../services/pdf_service.dart';
import '../services/pdf_settings_service.dart';
import '../services/word_service.dart';
import '../widgets/github_button.dart';
import '../widgets/lexora_glass.dart';
import '../widgets/release_notes_content.dart';
import '../beta/screens/beta_learning_screen.dart';
import 'history_screen.dart';
import 'history_hub_screen.dart';
import 'home_screen.dart';
import 'onboarding_screen.dart';
import 'pdf_customization_dialog.dart';
import 'pdf_reader_screen.dart';
import 'settings_screen.dart';
import 'search_screen.dart';

enum _GenerationCompleteAction { ignore, open, share }

class ShellScreen extends StatefulWidget {
  const ShellScreen({super.key});

  @override
  State<ShellScreen> createState() => _ShellScreenState();
}

class _ShellScreenState extends State<ShellScreen> with WidgetsBindingObserver {
  static const _onboardingKey = 'lexora.onboarding.completed.v1';
  static const _releaseNotesKey = 'lexora.release-notes.seen.$appVersion';
  static const _nativeNavigation = MethodChannel('lexora/native-navigation');
  final _settingsService = PdfSettingsService();
  final _pageController = PageController();
  final _generationProgress = GenerationProgress();
  final _wordService = WordService();
  final _documentService = DocumentExportService();
  final _historyService = HistoryService();
  final _haptics = const HapticService();
  final _notifications = NotificationService.instance;
  final _searchController = SearchScreenController();
  List<String> _vocabularyTerms = [];
  int _index = 0;
  int _recordsRevision = 0;
  int _wordHistoryRevision = 0;
  bool _appIsActive = true;
  bool? _onboardingCompleted;
  PdfSettings? _settings;
  bool _releaseNotesPending = false;
  bool _releaseNotesShowing = false;
  bool _searchShowingResult = false;
  bool _readerOpen = false;
  bool? _desktopSidebarExpandedPreference;
  bool? _nativeShellAvailable;
  Completer<void>? _resumeCompleter;
  Timer? _desktopResizeTimer;
  bool _desktopLiveResizing = false;

  bool get _isAndroid =>
      Platform.isAndroid ||
      debugDefaultTargetPlatformOverride == TargetPlatform.android;
  bool get _isIOS =>
      Platform.isIOS ||
      debugDefaultTargetPlatformOverride == TargetPlatform.iOS;
  bool get _isMobile => _isAndroid || _isIOS;
  bool get _isWidgetTest => Platform.environment['FLUTTER_TEST'] == 'true';
  bool get _isDesktop =>
      Platform.isMacOS || Platform.isWindows || Platform.isLinux;

  bool get _isWindows =>
      Platform.isWindows ||
      debugDefaultTargetPlatformOverride == TargetPlatform.windows;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if ((Platform.isMacOS || Platform.isIOS) && !_isWidgetTest) {
      _nativeNavigation.setMethodCallHandler(_handleNativeNavigation);
      unawaited(_detectNativeShell());
    } else {
      _nativeShellAvailable = false;
    }
    _loadInitialState();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if ((Platform.isMacOS || Platform.isIOS) && !_isWidgetTest) {
      _nativeNavigation.setMethodCallHandler(null);
    }
    _pageController.dispose();
    _generationProgress.dispose();
    _desktopResizeTimer?.cancel();
    if (_resumeCompleter?.isCompleted == false) _resumeCompleter!.complete();
    super.dispose();
  }

  @override
  void didChangeMetrics() {
    super.didChangeMetrics();
    if (!_isDesktop || !mounted) return;
    _desktopResizeTimer?.cancel();
    if (!_desktopLiveResizing) {
      setState(() => _desktopLiveResizing = true);
    }
    _desktopResizeTimer = Timer(const Duration(milliseconds: 140), () {
      if (mounted) setState(() => _desktopLiveResizing = false);
    });
  }

  Future<void> _detectNativeShell() async {
    var available = false;
    try {
      available =
          await _nativeNavigation.invokeMethod<bool>('isAvailable') ?? false;
    } on MissingPluginException {
      available = false;
    } on PlatformException {
      available = false;
    }
    if (mounted) {
      setState(() => _nativeShellAvailable = available);
      if (available && _onboardingCompleted != null) {
        unawaited(
          _nativeNavigation.invokeMethod<void>(
            'navigationVisibility',
            _onboardingCompleted,
          ),
        );
      }
    }
  }

  Future<void> _handleNativeNavigation(MethodCall call) async {
    if (call.method == 'resetSearch') {
      if (mounted) _resetSearchHome();
      return;
    }
    if (call.method != 'selectPage') return;
    final page = call.arguments as int?;
    if (page == null || page < 0 || page > 5 || !mounted) return;
    if (_readerOpen && Navigator.of(context).canPop()) {
      Navigator.of(context).popUntil((route) => route.isFirst);
      _readerOpen = false;
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
    }
    _selectPage(page, animate: false);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    DeveloperLogService.instance.log(
      'app.lifecycle',
      data: {'state': state.name, 'page': _index},
    );
    if (_isAndroid) {
      if (state == AppLifecycleState.resumed) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) unawaited(_synchronizeAndroidAfterResume());
        });
      } else {
        _dismissAndroidKeyboard();
      }
    }
    final active = state == AppLifecycleState.resumed;
    if (active && _resumeCompleter?.isCompleted == false) {
      _resumeCompleter!.complete();
      _resumeCompleter = null;
    }
    if (_appIsActive != active && mounted) {
      setState(() => _appIsActive = active);
    }
  }

  void _dismissAndroidKeyboard() {
    FocusManager.instance.primaryFocus?.unfocus();
    unawaited(SystemChannels.textInput.invokeMethod<void>('TextInput.hide'));
  }

  Future<void> _synchronizeAndroidAfterResume() async {
    _dismissAndroidKeyboard();
    // Android can restore the Flutter surface before dispatching the final IME
    // inset. Repeating the hide request on the next frame prevents a stale
    // keyboard height from surviving the trip through the launcher.
    await Future<void>.delayed(const Duration(milliseconds: 120));
    if (!mounted) return;
    _dismissAndroidKeyboard();
    if (_pageController.hasClients) {
      // A PageView ballistic animation can be suspended while Android parks
      // the Flutter surface. Jumping to the selected page on resume releases
      // the stale gesture/animation state that otherwise makes the whole UI
      // appear frozen after a long idle period.
      _pageController.jumpToPage(_index);
    }
    setState(() {});
  }

  Future<void> _waitUntilAppIsActive() async {
    if (_appIsActive || !mounted) return;
    _resumeCompleter ??= Completer<void>();
    await _resumeCompleter!.future;
  }

  Future<void> _loadInitialState() async {
    final preferences = await SharedPreferences.getInstance();
    final settings = await _settingsService.load();
    if (mounted) {
      setState(() {
        _onboardingCompleted = preferences.getBool(_onboardingKey) ?? false;
        _settings = settings;
        _releaseNotesPending =
            !(preferences.getBool(_releaseNotesKey) ?? false);
      });
      if (_nativeShellAvailable == true) {
        unawaited(
          _nativeNavigation.invokeMethod<void>(
            'navigationVisibility',
            _onboardingCompleted,
          ),
        );
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _onboardingCompleted == true) {
          unawaited(_showReleaseNotesIfNeeded());
        }
      });
    }
  }

  Future<void> _finishOnboarding() async {
    DeveloperLogService.instance.log('onboarding.completed');
    final preferences = await SharedPreferences.getInstance();
    await preferences.setBool(_onboardingKey, true);
    if (mounted) {
      setState(() => _onboardingCompleted = true);
      if (_nativeShellAvailable == true) {
        unawaited(
          _nativeNavigation.invokeMethod<void>('navigationVisibility', true),
        );
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_showReleaseNotesIfNeeded());
      });
    }
  }

  Future<void> _showReleaseNotesIfNeeded() async {
    if (!_releaseNotesPending || _releaseNotesShowing || !mounted) return;
    _releaseNotesShowing = true;
    final strings = AppLocalizations.of(context);
    final notes = strings.isZh ? releaseNotesZh : releaseNotesEn;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        icon: const Icon(Icons.auto_awesome_rounded),
        title: Text('Lexora $appVersion · ${strings.whatsNew}'),
        content: ReleaseNotesContent(notes: notes, isZh: strings.isZh),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(strings.continueLabel),
          ),
        ],
      ),
    );
    final preferences = await SharedPreferences.getInstance();
    await preferences.setBool(_releaseNotesKey, true);
    if (mounted) {
      setState(() => _releaseNotesPending = false);
    }
    _releaseNotesShowing = false;
  }

  void _selectPage(int value, {bool animate = true}) {
    if (value == _index) return;
    final previous = _index;
    _dismissAndroidHomeKeyboard(value);
    setState(() => _index = value);
    if (_isMobile && _pageController.hasClients) {
      // Bottom navigation selects one destination. It must not activate every
      // PageView between the current page and that destination. Animating
      // 0 -> 5 used to publish the intermediate learning index (4) through
      // onPageChanged and could leave a quick second tap on the wrong page.
      // Direct positioning keeps taps deterministic; user swipes still use
      // the PageView's native motion.
      _pageController.jumpToPage(value);
    }
    if (_nativeShellAvailable == true) {
      unawaited(_nativeNavigation.invokeMethod<void>('pageChanged', value));
    }
    DeveloperLogService.instance.log(
      'navigation.page_changed',
      data: {'from': previous, 'to': value, 'animated': animate && !_isMobile},
    );
  }

  void _resetSearchHome() {
    _searchController.reset();
    if (_index != 0) {
      _selectPage(0);
    } else if (_searchShowingResult) {
      setState(() => _searchShowingResult = false);
    }
  }

  void _dismissAndroidHomeKeyboard(int destination) {
    if (!_isAndroid) return;
    FocusManager.instance.primaryFocus?.unfocus();
    unawaited(SystemChannels.textInput.invokeMethod<void>('TextInput.hide'));
  }

  void _updateSettings(PdfSettings settings) {
    DeveloperLogService.instance.log(
      'settings.changed',
      data: {
        'format': settings.format.name,
        'pageSize': settings.pageSize.name,
        'fontSize': settings.fontSize.name,
        'exampleAmount': settings.exampleAmount.name,
        'smartReorder': settings.smartReorder,
        'minimalMode': settings.minimalMode,
        'searchTextScale': settings.searchTextScale,
        'typography': {
          'word': settings.typography.word,
          'phonetic': settings.typography.phonetic,
          'definition': settings.typography.definition,
          'related': settings.typography.related,
          'example': settings.typography.example,
          'phrase': settings.typography.phrase,
        },
      },
    );
    setState(() => _settings = settings);
    unawaited(_settingsService.save(settings));
  }

  void _toggleVocabularyFromSheet(WordEntry entry) {
    final next = [..._vocabularyTerms];
    final normalized = entry.word.trim().toLowerCase();
    final index = next.indexWhere(
      (item) => item.trim().toLowerCase() == normalized,
    );
    final added = index < 0;
    setState(() {
      if (added) {
        next.add(entry.word);
      } else {
        next.removeAt(index);
      }
      _vocabularyTerms = next;
    });
    unawaited(_haptics.selection());
    DeveloperLogService.instance.log(
      'ui.vocabulary.sheet_toggled',
      data: {'term': entry.word, 'added': added, 'total': next.length},
    );
  }

  Future<void> _showPdfCustomizer() async {
    DeveloperLogService.instance.log('customizer.opened');
    FocusManager.instance.primaryFocus?.unfocus(
      disposition: UnfocusDisposition.scope,
    );
    await SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
    if (!mounted) return;
    PdfSettings? updated;
    if (Platform.isMacOS && _nativeShellAvailable == true) {
      try {
        final result = await _nativeNavigation.invokeMapMethod<String, dynamic>(
          'showCustomization',
          _nativeCustomizationArguments(_settings!),
        );
        if (result != null) {
          updated = _settingsFromNativeCustomization(result, _settings!);
        }
      } on MissingPluginException {
        if (!mounted) return;
        updated = await showPdfCustomizationDialog(context, _settings!);
      } on PlatformException {
        if (!mounted) return;
        updated = await showPdfCustomizationDialog(context, _settings!);
      }
    } else {
      updated = await showPdfCustomizationDialog(context, _settings!);
    }
    if (updated != null && mounted) _updateSettings(updated);
    DeveloperLogService.instance.log(
      'customizer.closed',
      data: {'saved': updated != null},
    );
    FocusManager.instance.primaryFocus?.unfocus(
      disposition: UnfocusDisposition.scope,
    );
    await SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
  }

  Map<String, Object> _nativeCustomizationArguments(PdfSettings settings) => {
    'format': settings.format.name,
    'pageSize': settings.pageSize.name,
    'preset': settings.fontSize.name,
    'exampleAmount': settings.exampleAmount.name,
    'smartReorder': settings.smartReorder,
    'minimalMode': settings.minimalMode,
    'word': settings.typography.word,
    'phonetic': settings.typography.phonetic,
    'definition': settings.typography.definition,
    'related': settings.typography.related,
    'example': settings.typography.example,
    'phrase': settings.typography.phrase,
  };

  PdfSettings _settingsFromNativeCustomization(
    Map<String, dynamic> values,
    PdfSettings fallback,
  ) {
    T named<T extends Enum>(List<T> options, String key, T defaultValue) {
      final name = values[key];
      for (final option in options) {
        if (option.name == name) return option;
      }
      return defaultValue;
    }

    double number(String key, double defaultValue) =>
        (values[key] as num?)?.toDouble() ?? defaultValue;

    return PdfSettings(
      format: named(BookFormat.values, 'format', fallback.format),
      pageSize: named(BookPageSize.values, 'pageSize', fallback.pageSize),
      fontSize: named(PdfFontSize.values, 'preset', fallback.fontSize),
      exampleAmount: named(
        ExampleAmount.values,
        'exampleAmount',
        fallback.exampleAmount,
      ),
      smartReorder: values['smartReorder'] as bool? ?? fallback.smartReorder,
      minimalMode: values['minimalMode'] as bool? ?? fallback.minimalMode,
      searchTextScale: fallback.searchTextScale,
      typography: PdfTypography(
        word: number('word', fallback.typography.word),
        phonetic: number('phonetic', fallback.typography.phonetic),
        definition: number('definition', fallback.typography.definition),
        related: number('related', fallback.typography.related),
        example: number('example', fallback.typography.example),
        phrase: number('phrase', fallback.typography.phrase),
      ),
    );
  }

  void _startGeneration(List<String> terms) {
    if (_generationProgress.isRunning) return;
    unawaited(_runGeneration(terms));
  }

  Future<void> _runGeneration(List<String> terms) async {
    final strings = AppLocalizations.of(context);
    final settings = _settings!;
    DeveloperLogService.instance.log(
      'generation.started',
      data: {
        'count': terms.length,
        'termSample': terms.take(20).toList(growable: false),
        'format': settings.format.name,
        'pageSize': settings.pageSize.name,
        'fontSize': settings.fontSize.name,
        'smartReorder': settings.smartReorder,
        'minimalMode': settings.minimalMode,
      },
    );
    _generationProgress.start(terms.length);
    if (mounted) setState(() {});
    unawaited(_haptics.generationStarted());
    unawaited(_notifications.requestPermission());
    try {
      final result = await _wordService.lookupAll(
        terms,
        exampleCount: settings.exampleAmount.count,
        maxConcurrency: 12,
        onProgress: _generationProgress.updateLookup,
      );
      if (result.entries.isEmpty) {
        _generationProgress.fail(strings.noItemsGenerated);
        if (mounted) setState(() {});
        if (mounted && result.failures.isNotEmpty) {
          await _showLookupResults(
            result.failures,
            result.fuzzyMatches,
            generated: false,
          );
        }
        return;
      }

      _generationProgress.typesetting();
      final book = await _documentService.create(
        result.entries,
        format: settings.format,
        fontSize: settings.fontSize,
        typography: settings.typography,
        pageSize: settings.pageSize,
        smartReorder: settings.smartReorder,
        minimalMode: settings.minimalMode,
      );
      await _historyService.save(book);
      await _historyService.recordWords(result.entries, book.createdAt);
      _generationProgress.complete();
      DeveloperLogService.instance.log(
        'generation.completed',
        data: {
          'bookId': book.id,
          'path': book.path,
          'entries': result.entries.length,
          'failures': result.failures.length,
          'fuzzyMatches': result.fuzzyMatches.length,
        },
      );
      await _haptics.generationCompleted();
      if (!mounted) return;
      setState(() {
        _recordsRevision++;
        _wordHistoryRevision++;
      });
      if (!_appIsActive) {
        await _notifications.showGenerationComplete(
          entryCount: result.entries.length,
          isZh: strings.isZh,
        );
        // Never create a modal route while Android has parked the Flutter
        // surface. A background dialog can leave a stale modal barrier after
        // long idle periods and make the resumed UI appear completely frozen.
        await _waitUntilAppIsActive();
      }
      if (mounted) {
        await _showGenerationComplete(
          book,
          failures: result.failures,
          fuzzyMatches: result.fuzzyMatches,
        );
      }
    } catch (error, stack) {
      DeveloperLogService.instance.log(
        'generation.failed',
        error: error,
        stackTrace: stack,
        data: {
          'count': terms.length,
          'termSample': terms.take(20).toList(growable: false),
        },
      );
      _generationProgress.fail(error.toString());
      if (mounted) {
        setState(() {});
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(strings.generationError(error.toString()))),
        );
      }
    }
  }

  Future<void> _shareBook(GeneratedBook book) async {
    final strings = AppLocalizations.of(context);
    DeveloperLogService.instance.log(
      'share.book_requested',
      data: {'id': book.id, 'format': book.format.name, 'paths': book.allPaths},
    );
    await Share.shareXFiles([
      for (final path in book.allPaths)
        XFile(path, mimeType: book.format.mimeType),
    ], subject: strings.vocabularyBook);
  }

  Future<void> _openBook(GeneratedBook book) async {
    DeveloperLogService.instance.log(
      'reader.opened',
      data: {'id': book.id, 'format': book.format.name, 'path': book.path},
    );
    const recordsPage = 2;
    _selectPage(recordsPage, animate: false);
    final isPdf = book.format == BookFormat.pdf;
    _readerOpen = true;
    await Navigator.of(context).push(
      PageRouteBuilder<void>(
        // Rasterizing the first PDF pages and animating the entire route at
        // the same time competes for the UI/GPU frame budget. PDF reading is a
        // frequent action, so open it immediately; lighter readers keep the
        // short interruptible fade.
        allowSnapshotting: !isPdf,
        transitionDuration: isPdf
            ? Duration.zero
            : const Duration(milliseconds: 170),
        reverseTransitionDuration: isPdf
            ? Duration.zero
            : const Duration(milliseconds: 110),
        pageBuilder: (_, __, ___) => PdfReaderScreen(book: book),
        transitionsBuilder: (_, animation, __, child) => isPdf
            ? child
            : FadeTransition(
                opacity: CurvedAnimation(
                  parent: animation,
                  curve: const Cubic(.23, 1, .32, 1),
                  reverseCurve: Curves.easeOut,
                ),
                child: child,
              ),
      ),
    );
    _readerOpen = false;
    if (mounted) _selectPage(recordsPage, animate: false);
    DeveloperLogService.instance.log(
      'reader.closed',
      data: {'id': book.id, 'format': book.format.name},
    );
  }

  Future<void> _showGenerationComplete(
    GeneratedBook book, {
    List<LookupFailure> failures = const [],
    List<FuzzyMatch> fuzzyMatches = const [],
  }) async {
    final strings = AppLocalizations.of(context);
    final itemCount = failures.length + fuzzyMatches.length;
    final listHeight = (itemCount * 48.0).clamp(64.0, 190.0).toDouble();
    final action = await showDialog<_GenerationCompleteAction>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        icon: const Icon(Icons.check_circle_rounded),
        title: Text(strings.generationCompleted),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 430, maxHeight: 520),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(strings.generationReadyBody),
              if (itemCount > 0) ...[
                const SizedBox(height: 14),
                const Divider(height: 1),
                const SizedBox(height: 12),
                Text(
                  strings.lookupResultsTitle,
                  style: Theme.of(dialogContext).textTheme.titleSmall,
                ),
                const SizedBox(height: 4),
                Text(
                  fuzzyMatches.isNotEmpty
                      ? strings.lookupResultsBody(failures.isNotEmpty)
                      : strings.skippedItemsBody,
                  style: Theme.of(dialogContext).textTheme.bodySmall,
                ),
                const SizedBox(height: 10),
                SizedBox(
                  height: listHeight,
                  child: Scrollbar(
                    child: ListView.separated(
                      padding: EdgeInsets.zero,
                      itemCount: itemCount,
                      separatorBuilder: (_, __) => const Divider(height: 10),
                      itemBuilder: (context, index) => _lookupResultRow(
                        context,
                        strings,
                        failures,
                        fuzzyMatches,
                        index,
                      ),
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 22),
              Row(
                children: [
                  Expanded(
                    child: TextButton(
                      onPressed: () => Navigator.of(
                        dialogContext,
                      ).pop(_GenerationCompleteAction.ignore),
                      child: Text(strings.stayHere),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: FilledButton(
                      onPressed: () => Navigator.of(
                        dialogContext,
                      ).pop(_GenerationCompleteAction.share),
                      child: Text(strings.shareNow),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: FilledButton(
                      onPressed: () => Navigator.of(
                        dialogContext,
                      ).pop(_GenerationCompleteAction.open),
                      child: Text(strings.viewGenerated),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted) return;
    if (action == _GenerationCompleteAction.open) {
      await _openBook(book);
    } else if (action == _GenerationCompleteAction.share) {
      await _shareBook(book);
    }
  }

  Future<void> _showLookupResults(
    List<LookupFailure> failures,
    List<FuzzyMatch> fuzzyMatches, {
    required bool generated,
  }) async {
    final strings = AppLocalizations.of(context);
    final itemCount = failures.length + fuzzyMatches.length;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        icon: const Icon(Icons.manage_search_rounded),
        title: Text(
          fuzzyMatches.isEmpty
              ? strings.skippedItemsTitle
              : strings.lookupResultsTitle,
        ),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420, maxHeight: 340),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                fuzzyMatches.isNotEmpty
                    ? strings.lookupResultsBody(failures.isNotEmpty)
                    : (generated
                          ? strings.skippedItemsBody
                          : strings.noItemsGenerated),
              ),
              const SizedBox(height: 12),
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: itemCount,
                  separatorBuilder: (_, __) => const Divider(height: 12),
                  itemBuilder: (context, index) => _lookupResultRow(
                    context,
                    strings,
                    failures,
                    fuzzyMatches,
                    index,
                  ),
                ),
              ),
            ],
          ),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(strings.gotIt),
          ),
        ],
      ),
    );
  }

  Widget _lookupResultRow(
    BuildContext context,
    AppLocalizations strings,
    List<LookupFailure> failures,
    List<FuzzyMatch> fuzzyMatches,
    int index,
  ) {
    final isFailure = index < failures.length;
    final text = isFailure
        ? failures[index].term
        : strings.fuzzyMatchedTerm(
            fuzzyMatches[index - failures.length].term,
            fuzzyMatches[index - failures.length].matchedTerm,
          );
    final color = isFailure
        ? Theme.of(context).colorScheme.error
        : Colors.amber.shade700;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Icon(
            Icons.close_rounded,
            size: 17,
            color: color,
            semanticLabel: isFailure
                ? strings.lookupFailed
                : strings.fuzzyMatched,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_onboardingCompleted == null || _settings == null) {
      return Scaffold(
        backgroundColor: Theme.of(context).colorScheme.surface,
        body: const Center(child: CircularProgressIndicator()),
      );
    }
    if (!_onboardingCompleted!) {
      return OnboardingScreen(onFinished: _finishOnboarding);
    }

    final strings = AppLocalizations.of(context);
    if ((Platform.isMacOS || Platform.isIOS) && _nativeShellAvailable == null) {
      return const Scaffold(
        backgroundColor: Colors.transparent,
        body: SizedBox.expand(),
      );
    }
    final windowWidth = MediaQuery.sizeOf(context).width;
    // Native SwiftUI owns iPhone/iPad navigation. Keep Flutter focused on the
    // shared feature pages even on a wide iPad so two navigation systems are
    // never rendered at the same time.
    final wide = _isIOS && _nativeShellAvailable == true
        ? false
        : _isMobile
        ? windowWidth >= 680
        : windowWidth >= 520;
    final autoExpandedNavigation = windowWidth >= 820;
    final expandedNavigation =
        autoExpandedNavigation && (_desktopSidebarExpandedPreference ?? true);
    // Keep the search surface focused on the dictionary. GitHub remains
    // available from Vocabulary Book and Settings, but never floats over the
    // search home, suggestions, loading state, or results.
    final showGitHub = _index == 1;
    final pages = [
      SearchScreen(
        active: _index == 0,
        controller: _searchController,
        vocabularyTerms: _vocabularyTerms,
        onVocabularyChanged: (terms) =>
            setState(() => _vocabularyTerms = [...terms]),
        onHistoryChanged: () => setState(() => _wordHistoryRevision++),
        onResultVisibilityChanged: (visible) {
          if (_searchShowingResult == visible || !mounted) return;
          setState(() => _searchShowingResult = visible);
        },
        textScale: _settings!.searchTextScale,
        wordService: _wordService,
      ),
      HomeScreen(
        active: _index == 1,
        settings: _settings!,
        generationRunning: _generationProgress.isRunning,
        words: _vocabularyTerms,
        onWordsChanged: (terms) {
          if (listEquals(terms, _vocabularyTerms)) return;
          setState(() => _vocabularyTerms = [...terms]);
        },
        onStartGeneration: _startGeneration,
        onCustomizePdf: _showPdfCustomizer,
      ),
      HistoryScreen(
        key: ValueKey(_recordsRevision),
        progress: _generationProgress,
        onOpenBook: _openBook,
      ),
      HistoryHubScreen(
        key: ValueKey(_wordHistoryRevision),
        generationRunning: _generationProgress.isRunning,
        onRegenerate: _startGeneration,
        onCustomizePdf: _showPdfCustomizer,
        onSearch: (record) => showLexoraWordSheet(
          context: context,
          term: record.resolvedWord,
          initialEntry: record.entry,
          wordService: _wordService,
          vocabularyTerms: _vocabularyTerms,
          onToggleVocabulary: _toggleVocabularyFromSheet,
        ),
        onCreateVocabularyBook: (terms) {
          final merged = <String>{..._vocabularyTerms, ...terms}.toList();
          setState(() => _vocabularyTerms = merged);
          _dismissAndroidKeyboard();
          _selectPage(1, animate: false);
        },
      ),
      BetaLearningScreen(active: _index == 4),
      SettingsScreen(
        settings: _settings!,
        onChanged: _updateSettings,
        onOpenTypography: _showPdfCustomizer,
        onClearSearchCache: _wordService.clearCaches,
        onGetSearchCacheSize: _wordService.persistentCacheSizeBytes,
      ),
    ];
    final pageSurfaceColor = _isIOS && _nativeShellAvailable == true
        ? Colors.transparent
        : Theme.of(context).scaffoldBackgroundColor;
    final pageContent = _isMobile
        ? ColoredBox(
            color: pageSurfaceColor,
            child: PageView(
              controller: _pageController,
              physics: _LexoraPagePhysics(
                parent: _isIOS
                    ? const BouncingScrollPhysics()
                    : const ClampingScrollPhysics(),
              ),
              clipBehavior: Clip.hardEdge,
              allowImplicitScrolling: false,
              onPageChanged: (value) {
                _dismissAndroidHomeKeyboard(value);
                if (_index != value) {
                  setState(() => _index = value);
                  if (_nativeShellAvailable == true) {
                    unawaited(
                      _nativeNavigation.invokeMethod<void>(
                        'pageChanged',
                        value,
                      ),
                    );
                  }
                }
              },
              children: [
                for (final page in pages)
                  RepaintBoundary(
                    child: ColoredBox(
                      color: pageSurfaceColor,
                      child: page,
                    ),
                  ),
              ],
            ),
          )
        : IndexedStack(index: _index, children: pages);
    final body = LexoraGlassBackdrop(
      child: Stack(
        children: [
          pageContent,
          if (_isMobile && !(_isIOS && _nativeShellAvailable == true))
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: MediaQuery.paddingOf(context).top + 14,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Theme.of(context).scaffoldBackgroundColor,
                        Theme.of(
                          context,
                        ).scaffoldBackgroundColor.withValues(alpha: .0),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          if (showGitHub)
            const Positioned(
              top: 16,
              right: 20,
              child: SafeArea(child: GitHubButton()),
            ),
        ],
      ),
    );

    final destinations = [
      NavigationRailDestination(
        icon: const Icon(Icons.search_rounded),
        selectedIcon: const Icon(Icons.manage_search_rounded),
        label: Text(strings.words),
      ),
      NavigationRailDestination(
        icon: const Icon(Icons.auto_stories_outlined),
        selectedIcon: const Icon(Icons.auto_stories_rounded),
        label: Text(strings.vocabularyBookLabel),
      ),
      NavigationRailDestination(
        icon: const Icon(Icons.receipt_long_outlined),
        selectedIcon: const Icon(Icons.receipt_long_rounded),
        label: Text(strings.generationRecords),
      ),
      NavigationRailDestination(
        icon: const Icon(Icons.history_outlined),
        selectedIcon: const Icon(Icons.history_rounded),
        label: Text(strings.history),
      ),
      const NavigationRailDestination(
        icon: Icon(Icons.school_outlined),
        selectedIcon: Icon(Icons.school_rounded),
        label: Text('学习 Beta'),
      ),
      NavigationRailDestination(
        icon: const Icon(Icons.settings_outlined),
        selectedIcon: const Icon(Icons.settings_rounded),
        label: Text(strings.settings),
      ),
    ];

    if (Platform.isMacOS && _nativeShellAvailable == true) {
      return Scaffold(
        backgroundColor: Colors.transparent,
        resizeToAvoidBottomInset: true,
        body: body,
      );
    }

    if (wide && _isWindows) {
      return _WindowsFluentShell(
        selectedIndex: _index,
        expanded: expandedNavigation,
        canToggle: autoExpandedNavigation,
        body: body,
        labels: [
          strings.words,
          strings.vocabularyBookLabel,
          strings.generationRecords,
          strings.history,
          '学习 Beta',
          strings.settings,
        ],
        onSelected: _selectPage,
        onSearchRepeated: _resetSearchHome,
        onExpandedChanged: (expanded) => setState(() {
          _desktopSidebarExpandedPreference = expanded;
        }),
      );
    }

    if (wide) {
      return Scaffold(
        // The generated Windows runner has an opaque light window. Using a
        // transparent Scaffold here exposes the runner's black clear color
        // around desktop pages, especially during the first frame.
        backgroundColor: Platform.isMacOS
            ? Colors.transparent
            : Theme.of(context).scaffoldBackgroundColor,
        resizeToAvoidBottomInset: !_isAndroid,
        body: Row(
          children: [
            AnimatedContainer(
              key: const Key('desktop-sidebar'),
              duration:
                  MediaQuery.disableAnimationsOf(context) ||
                      _desktopLiveResizing
                  ? Duration.zero
                  : const Duration(milliseconds: 220),
              curve: const Cubic(.23, 1, .32, 1),
              width: expandedNavigation ? 220 : 76,
              clipBehavior: Clip.hardEdge,
              decoration: const BoxDecoration(),
              child: _DesktopSidebar(
                selectedIndex: _index,
                destinations: destinations,
                onSelected: _selectPage,
                onSearchDoubleTap: _resetSearchHome,
                expanded: expandedNavigation,
                canToggle: autoExpandedNavigation,
                isMacOS: Platform.isMacOS,
                onToggle: () => setState(() {
                  _desktopSidebarExpandedPreference = !expandedNavigation;
                }),
              ),
            ),
            VerticalDivider(
              width: 1,
              color: Theme.of(
                context,
              ).colorScheme.outlineVariant.withValues(alpha: .45),
            ),
            Expanded(child: body),
          ],
        ),
      );
    }

    return Scaffold(
      backgroundColor: _isIOS && _nativeShellAvailable == true
          ? Colors.transparent
          : Theme.of(context).scaffoldBackgroundColor,
      // The Android IME inset can remain stale for one frame after returning
      // from the launcher. Keeping the app shell at full height prevents that
      // stale value from reserving a large blank area. Dialogs that need to sit
      // above the live keyboard handle viewInsets locally.
      resizeToAvoidBottomInset: !_isAndroid,
      body: body,
      extendBody: _isMobile && !(_isIOS && _nativeShellAvailable == true),
      bottomNavigationBar: _isIOS && _nativeShellAvailable == true
          ? null
          : ClipRect(
              child: BackdropFilter(
                filter: ImageFilter.blur(
                  sigmaX: _isIOS ? 22 : 0,
                  sigmaY: _isIOS ? 22 : 0,
                ),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: Theme.of(
                      context,
                    ).colorScheme.surface.withValues(alpha: _isIOS ? .82 : .96),
                    border: Border(
                      top: BorderSide(
                        color: Theme.of(
                          context,
                        ).colorScheme.outlineVariant.withValues(alpha: .3),
                      ),
                    ),
                  ),
                  child: NavigationBar(
                    backgroundColor: Colors.transparent,
                    shadowColor: Colors.transparent,
                    selectedIndex: _index,
                    onDestinationSelected: _selectPage,
                    destinations: [
                      NavigationDestination(
                        icon: destinations[0].icon,
                        selectedIcon: destinations[0].selectedIcon,
                        label: strings.words,
                      ),
                      NavigationDestination(
                        icon: destinations[1].icon,
                        selectedIcon: destinations[1].selectedIcon,
                        label: strings.vocabularyBookLabel,
                      ),
                      NavigationDestination(
                        icon: destinations[2].icon,
                        selectedIcon: destinations[2].selectedIcon,
                        label: strings.generationRecords,
                      ),
                      NavigationDestination(
                        icon: destinations[3].icon,
                        selectedIcon: destinations[3].selectedIcon,
                        label: strings.history,
                      ),
                      NavigationDestination(
                        icon: destinations[4].icon,
                        selectedIcon: destinations[4].selectedIcon,
                        label: '学习',
                      ),
                      NavigationDestination(
                        icon: destinations[5].icon,
                        selectedIcon: destinations[5].selectedIcon,
                        label: strings.settings,
                      ),
                    ],
                  ),
                ),
              ),
            ),
    );
  }
}

class _LexoraPagePhysics extends PageScrollPhysics {
  const _LexoraPagePhysics({super.parent});

  @override
  _LexoraPagePhysics applyTo(ScrollPhysics? ancestor) =>
      _LexoraPagePhysics(parent: buildParent(ancestor));

  @override
  SpringDescription get spring =>
      const SpringDescription(mass: .9, stiffness: 260, damping: 31);
}

class _WindowsFluentShell extends StatefulWidget {
  const _WindowsFluentShell({
    required this.selectedIndex,
    required this.expanded,
    required this.canToggle,
    required this.body,
    required this.labels,
    required this.onSelected,
    required this.onSearchRepeated,
    required this.onExpandedChanged,
  });

  final int selectedIndex;
  final bool expanded;
  final bool canToggle;
  final Widget body;
  final List<String> labels;
  final ValueChanged<int> onSelected;
  final VoidCallback onSearchRepeated;
  final ValueChanged<bool> onExpandedChanged;

  @override
  State<_WindowsFluentShell> createState() => _WindowsFluentShellState();
}

class _WindowsFluentShellState extends State<_WindowsFluentShell> {
  DateTime? _lastSearchPress;

  void _handleItemPressed(int index) {
    final now = DateTime.now();
    if (index == 0 && widget.selectedIndex == 0) {
      final previous = _lastSearchPress;
      if (previous != null && now.difference(previous).inMilliseconds <= 360) {
        widget.onSearchRepeated();
        _lastSearchPress = null;
        return;
      }
      _lastSearchPress = now;
    } else {
      _lastSearchPress = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final accent = fluent.Colors.blue;
    final typography = _windowsFluentTypography(Brightness.light);
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final fluentTheme = fluent.FluentThemeData(
      brightness: Brightness.light,
      accentColor: accent,
      fontFamily: 'Segoe UI Variable',
      typography: typography,
      scaffoldBackgroundColor: const Color(0xFFF3F3F3),
      animationCurve: const Cubic(.23, 1, .32, 1),
      fasterAnimationDuration: reduceMotion
          ? Duration.zero
          : const Duration(milliseconds: 90),
      fastAnimationDuration: reduceMotion
          ? Duration.zero
          : const Duration(milliseconds: 160),
      mediumAnimationDuration: reduceMotion
          ? Duration.zero
          : const Duration(milliseconds: 210),
      slowAnimationDuration: reduceMotion
          ? Duration.zero
          : const Duration(milliseconds: 260),
      navigationPaneTheme: fluent.NavigationPaneThemeData(
        backgroundColor: const Color(0xFFF3F3F3),
        overlayBackgroundColor: const Color(0xFFF3F3F3),
        highlightColor: const Color(0xFF0067C0),
        animationDuration: reduceMotion
            ? Duration.zero
            : const Duration(milliseconds: 190),
        animationCurve: const Cubic(.23, 1, .32, 1),
        selectedTextStyle: WidgetStatePropertyAll(
          typography.body?.copyWith(fontWeight: FontWeight.w600),
        ),
        unselectedTextStyle: WidgetStatePropertyAll(
          typography.body?.copyWith(fontWeight: FontWeight.w400),
        ),
        selectedIconColor: const WidgetStatePropertyAll(Color(0xFF005FB8)),
        unselectedIconColor: const WidgetStatePropertyAll(Color(0xFF42474D)),
      ),
    );
    final icons = <IconData>[
      fluent.FluentIcons.search,
      fluent.FluentIcons.dictionary,
      fluent.FluentIcons.document,
      fluent.FluentIcons.history,
      fluent.FluentIcons.settings,
      fluent.FluentIcons.education,
    ];
    return fluent.FluentTheme(
      data: fluentTheme,
      child: fluent.NavigationView(
        key: const Key('windows-winui-navigation'),
        transitionBuilder: (child, animation) {
          if (reduceMotion) return child;
          final curved = CurvedAnimation(
            parent: animation,
            curve: const Cubic(.23, 1, .32, 1),
            reverseCurve: const Cubic(.4, 0, 1, 1),
          );
          return FadeTransition(
            opacity: curved,
            child: SlideTransition(
              position: Tween<Offset>(
                begin: const Offset(.018, 0),
                end: Offset.zero,
              ).animate(curved),
              child: child,
            ),
          );
        },
        paneBodyBuilder: (_, __) => Material(
          color: Theme.of(context).scaffoldBackgroundColor,
          child: widget.body,
        ),
        pane: fluent.NavigationPane(
          selected: widget.selectedIndex,
          onChanged: widget.onSelected,
          onItemPressed: _handleItemPressed,
          displayMode: widget.expanded
              ? fluent.PaneDisplayMode.expanded
              : fluent.PaneDisplayMode.compact,
          toggleable: widget.canToggle,
          size: const fluent.NavigationPaneSize(
            compactWidth: 68,
            openWidth: 224,
            openMinWidth: 224,
            openMaxWidth: 224,
            headerHeight: 56,
          ),
          header: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(7),
                child: Image.asset(
                  'assets/icon/lexora-icon.png',
                  width: 28,
                  height: 28,
                ),
              ),
              const SizedBox(width: 10),
              Text(
                'Lexora',
                style: typography.bodyStrong?.copyWith(fontSize: 15),
              ),
            ],
          ),
          items: [
            for (var index = 0; index < widget.labels.length; index++)
              fluent.PaneItem(
                key: ValueKey('windows-pane-item-$index'),
                icon: fluent.Icon(icons[index], size: 20),
                title: Text(widget.labels[index]),
                body: const SizedBox.expand(),
              ),
          ],
        ),
        onDisplayModeChanged: (mode) {
          if (!widget.canToggle) return;
          widget.onExpandedChanged(mode == fluent.PaneDisplayMode.expanded);
        },
      ),
    );
  }
}

fluent.Typography _windowsFluentTypography(Brightness brightness) {
  const fallback = <String>[
    'Microsoft YaHei UI',
    'Microsoft YaHei',
    'Segoe UI',
    'Arial',
  ];
  final base = fluent.Typography.fromBrightness(brightness: brightness);
  TextStyle? style(TextStyle? value) => value?.copyWith(
    fontFamily: 'Segoe UI Variable',
    fontFamilyFallback: fallback,
  );
  return fluent.Typography.raw(
    display: style(base.display),
    titleLarge: style(base.titleLarge),
    title: style(base.title),
    subtitle: style(base.subtitle),
    bodyLarge: style(base.bodyLarge),
    bodyStrong: style(base.bodyStrong),
    body: style(base.body),
    caption: style(base.caption),
  );
}

class _DesktopSidebar extends StatelessWidget {
  const _DesktopSidebar({
    required this.selectedIndex,
    required this.destinations,
    required this.onSelected,
    required this.onSearchDoubleTap,
    required this.expanded,
    required this.canToggle,
    required this.isMacOS,
    required this.onToggle,
  });

  final int selectedIndex;
  final List<NavigationRailDestination> destinations;
  final ValueChanged<int> onSelected;
  final VoidCallback onSearchDoubleTap;
  final bool expanded;
  final bool canToggle;
  final bool isMacOS;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final theme = Theme.of(context);
        // AnimatedContainer changes the constraint on every frame. Waiting
        // until there is enough real space before revealing labels prevents
        // text from overflowing during expansion, while hiding it early makes
        // the collapse feel continuous instead of snapping at the end.
        final showLabels = expanded && constraints.maxWidth >= 180;
        final content = SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 14, 12, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 2, 8, 18),
                  child: Row(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: Image.asset(
                          'assets/icon/lexora-icon.png',
                          width: 30,
                          height: 30,
                        ),
                      ),
                      if (showLabels) ...[
                        const SizedBox(width: 10),
                        Text(
                          'Lexora',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                            letterSpacing: -.4,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                for (var index = 0; index < destinations.length; index++) ...[
                  _DesktopSidebarItem(
                    selected: selectedIndex == index,
                    icon: selectedIndex == index
                        ? destinations[index].selectedIcon
                        : destinations[index].icon,
                    label: destinations[index].label,
                    onTap: () => onSelected(index),
                    onDoubleTap: index == 0 ? onSearchDoubleTap : null,
                    expanded: showLabels,
                  ),
                  const SizedBox(height: 4),
                ],
                const Spacer(),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  child: Row(
                    children: [
                      if (canToggle)
                        IconButton(
                          key: const Key('desktop-sidebar-toggle'),
                          tooltip: expanded
                              ? 'Collapse sidebar'
                              : 'Expand sidebar',
                          onPressed: onToggle,
                          icon: const Icon(Icons.menu_rounded),
                        ),
                      if (showLabels)
                        Expanded(
                          child: Text(
                            'Lexora $appVersion',
                            textAlign: TextAlign.right,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
        if (!isMacOS) return content;
        return ClipRect(
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 26, sigmaY: 26),
            child: ColoredBox(
              color: theme.colorScheme.surface.withValues(alpha: .46),
              child: content,
            ),
          ),
        );
      },
    );
  }
}

class _DesktopSidebarItem extends StatelessWidget {
  const _DesktopSidebarItem({
    required this.selected,
    required this.icon,
    required this.label,
    required this.onTap,
    this.onDoubleTap,
    required this.expanded,
  });

  final bool selected;
  final Widget icon;
  final Widget label;
  final VoidCallback onTap;
  final VoidCallback? onDoubleTap;
  final bool expanded;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final item = Material(
      color: selected
          ? theme.colorScheme.primary.withValues(alpha: .13)
          : Colors.transparent,
      borderRadius: BorderRadius.circular(9),
      child: InkWell(
        onTap: onTap,
        onDoubleTap: onDoubleTap,
        borderRadius: BorderRadius.circular(9),
        child: SizedBox(
          height: 42,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 11),
            child: Row(
              children: [
                IconTheme(
                  data: IconThemeData(
                    size: 20,
                    color: selected
                        ? theme.colorScheme.primary
                        : theme.colorScheme.onSurfaceVariant,
                  ),
                  child: icon,
                ),
                if (expanded) ...[
                  const SizedBox(width: 11),
                  Expanded(
                    child: DefaultTextStyle.merge(
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: selected
                            ? FontWeight.w600
                            : FontWeight.w500,
                      ),
                      child: label,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
    if (expanded) return item;
    final message = label is Text ? (label as Text).data : null;
    return Tooltip(message: message ?? '', child: item);
  }
}
