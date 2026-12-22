import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:file_selector/file_selector.dart';

import '../l10n/app_localizations.dart';
import '../services/document_import_service.dart';
import '../services/haptic_service.dart';
import '../services/pdf_service.dart';
import '../services/pdf_settings_service.dart';
import '../widgets/lexora_glass.dart';
import '../widgets/lexora_wordmark.dart';

enum WordSort { custom, alphabetical, length, difficulty }

typedef ImportFilePicker = Future<List<XFile>> Function();

class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    this.active = true,
    required this.settings,
    required this.generationRunning,
    this.words = const [],
    this.onWordsChanged,
    required this.onStartGeneration,
    required this.onCustomizePdf,
    this.importService = const DocumentImportService(),
    this.importFilePicker,
  });

  final PdfSettings settings;
  final bool active;
  final bool generationRunning;
  final List<String> words;
  final ValueChanged<List<String>>? onWordsChanged;
  final ValueChanged<List<String>> onStartGeneration;
  final VoidCallback onCustomizePdf;
  final DocumentImportService importService;
  final ImportFilePicker? importFilePicker;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _controller = TextEditingController();
  final _focusNode = FocusNode();
  late List<String> _words;
  final _haptics = const HapticService();
  WordSort _sort = WordSort.custom;
  bool _importing = false;

  @override
  void initState() {
    super.initState();
    _words = [...widget.words];
  }

  @override
  void didUpdateWidget(covariant HomeScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active && !widget.active) {
      _focusNode.unfocus();
      if (Platform.isAndroid) {
        unawaited(
          SystemChannels.textInput.invokeMethod<void>('TextInput.hide'),
        );
      }
    }
    if (!_sameWords(widget.words, _words)) {
      _words = [...widget.words];
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _addWord([String? raw]) {
    final strings = AppLocalizations.of(context);
    final word = (raw ?? _controller.text).trim().toLowerCase().replaceAll(
      RegExp(r'\s+'),
      ' ',
    );
    if (!RegExp(r"^[a-z][a-z'-]*(?:\s+[a-z][a-z'-]*)*$").hasMatch(word)) {
      _message(strings.invalidWord);
      return;
    }
    if (_words.contains(word)) {
      _message(strings.duplicate(word));
      return;
    }
    setState(() {
      _words.add(word);
      _controller.clear();
      _sort = WordSort.custom;
    });
    _emitWords();
    _focusNode.requestFocus();
  }

  void _applySort(WordSort value) {
    setState(() {
      _sort = value;
      switch (value) {
        case WordSort.custom:
          break;
        case WordSort.alphabetical:
          _words.sort();
          break;
        case WordSort.length:
          _words.sort((a, b) => a.length.compareTo(b.length));
          break;
        case WordSort.difficulty:
          _words.sort(
            (a, b) =>
                _estimatedDifficulty(a).compareTo(_estimatedDifficulty(b)),
          );
          break;
      }
    });
    _emitWords();
  }

  Future<List<XFile>> _pickImportFiles() => openFiles(
    acceptedTypeGroups: const [
      XTypeGroup(
        label: 'Word lists and documents',
        extensions: [
          'txt',
          'text',
          'md',
          'markdown',
          'csv',
          'tsv',
          'rtf',
          'doc',
          'docx',
          'odt',
          'pdf',
        ],
      ),
    ],
  );

  Future<void> _importFiles() async {
    if (_importing) return;
    final strings = AppLocalizations.of(context);
    List<XFile> files;
    try {
      files = await (widget.importFilePicker ?? _pickImportFiles)();
    } catch (error) {
      if (mounted) _message(strings.importFailed(error.toString()));
      return;
    }
    if (files.isEmpty || !mounted) return;

    setState(() => _importing = true);
    final imported = <String>[];
    final known = _words.toSet();
    var duplicates = 0;
    var invalid = 0;
    final errors = <String>[];
    try {
      for (final file in files) {
        try {
          final result = await widget.importService.extractBytes(
            fileName: file.name.isEmpty ? file.path : file.name,
            bytes: await file.readAsBytes(),
          );
          invalid += result.invalidLineCount;
          duplicates += result.duplicateLineCount;
          for (final term in result.terms) {
            if (known.add(term)) {
              imported.add(term);
            } else {
              duplicates++;
            }
          }
        } catch (error) {
          errors.add('${file.name}: $error');
        }
      }
    } finally {
      if (mounted) setState(() => _importing = false);
    }
    if (!mounted) return;

    if (imported.isNotEmpty) {
      setState(() {
        _words.addAll(imported);
        _sort = WordSort.custom;
      });
      _emitWords();
      _message(strings.importSummary(imported.length, duplicates, invalid));
    } else if (errors.isNotEmpty) {
      _message(strings.importFailed(errors.first));
    } else {
      _message(strings.noImportableEntries);
    }
  }

  int _estimatedDifficulty(String word) =>
      word.replaceAll(' ', '').length +
      word.split('').where((letter) => 'qxzj'.contains(letter)).length * 2;

  Future<void> _generate() async {
    if (_words.isEmpty || widget.generationRunning) return;
    final strings = AppLocalizations.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        icon: const Icon(Icons.auto_awesome_rounded),
        title: Text(strings.confirmGenerationTitle),
        content: Text(strings.confirmGenerationBody(_words.length)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(strings.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(strings.confirmGeneration),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    FocusManager.instance.primaryFocus?.unfocus();
    if (Platform.isAndroid) {
      await SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
      await Future<void>.delayed(const Duration(milliseconds: 120));
    }
    if (!mounted) return;
    final terms = List<String>.of(_words);
    setState(() {
      _words.clear();
      _sort = WordSort.custom;
    });
    _emitWords();
    widget.onStartGeneration(terms);
  }

  void _message(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final strings = AppLocalizations.of(context);
    final isMac = Platform.isMacOS;
    final isApple = LexoraPalette.isApplePlatform(context);
    final itemRadius = isApple ? 16.0 : 16.0;
    return SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: isMac ? 920 : 840),
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              isMac ? 36 : 20,
              isMac ? 28 : 20,
              isMac ? 36 : 20,
              16,
            ),
            child: Column(
              children: [
                if (!isMac && _words.isEmpty)
                  const SizedBox(height: 12)
                else
                  const SizedBox(height: 4),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          LexoraWordmark(
                            fontSize: isMac ? 36 : 38,
                            alignment: TextAlign.left,
                            hero: true,
                          ),
                          const SizedBox(height: 5),
                          Text(
                            strings.tagline,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (_words.isNotEmpty)
                      LexoraBadgePill(
                        label: strings.termCount(_words.length),
                        icon: Icons.auto_stories_rounded,
                        highlighted: true,
                      ),
                  ],
                ),
                const SizedBox(height: 18),
                LexoraGlassSurface(
                  elevated: true,
                  borderBeam: true,
                  padding: const EdgeInsets.all(16),
                  borderRadius: BorderRadius.circular(isApple ? 22 : 20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      TextField(
                        controller: _controller,
                        focusNode: _focusNode,
                        autofocus: false,
                        textInputAction: TextInputAction.done,
                        onSubmitted: _addWord,
                        decoration: InputDecoration(
                          hintText: strings.inputHint,
                          prefixIcon: const Icon(Icons.add_circle_outline_rounded),
                          suffixIcon: IconButton(
                            tooltip: strings.addWord,
                            onPressed: _addWord,
                            icon: const Icon(Icons.keyboard_return_rounded),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          OutlinedButton.icon(
                            onPressed: _importing ? null : _importFiles,
                            icon: _importing
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(Icons.upload_file_rounded, size: 18),
                            label: Text(
                              _importing
                                  ? strings.importingFile
                                  : strings.importFile,
                            ),
                          ),
                          OutlinedButton.icon(
                            onPressed: widget.onCustomizePdf,
                            icon: const Icon(Icons.tune_rounded, size: 18),
                            label: Text(
                              '${strings.pdfSettings} · '
                              '${_fontSizeLabel(strings, widget.settings.fontSize)} · '
                              '${_exampleLabel(strings, widget.settings.exampleAmount)}',
                            ),
                          ),
                          if (_words.isNotEmpty)
                            TextButton.icon(
                              onPressed: () {
                                setState(() {
                                  _words.clear();
                                  _sort = WordSort.custom;
                                });
                                _emitWords();
                              },
                              icon: const Icon(Icons.clear_all_rounded, size: 18),
                              label: Text(strings.isZh ? '清空列表' : 'Clear all'),
                            ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        strings.importFileHint,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 14),
                      SizedBox(
                        width: double.infinity,
                        height: isMac ? 46 : 50,
                        child: FilledButton.icon(
                          onPressed: _words.isEmpty || widget.generationRunning
                              ? null
                              : _generate,
                          icon: widget.generationRunning
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.auto_awesome_rounded),
                          label: Text(
                            widget.generationRunning
                                ? strings.generationInProgress
                                : _words.isEmpty
                                ? strings.generate
                                : '${strings.generate} (${_words.length})',
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                if (_words.isNotEmpty)
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          strings.termCount(_words.length),
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      PopupMenuButton<WordSort>(
                        initialValue: _sort,
                        onSelected: _applySort,
                        tooltip: strings.sortWords,
                        itemBuilder: (context) => [
                          PopupMenuItem(
                            value: WordSort.custom,
                            child: Text(strings.customOrder),
                          ),
                          PopupMenuItem(
                            value: WordSort.alphabetical,
                            child: Text(strings.alphabetical),
                          ),
                          PopupMenuItem(
                            value: WordSort.length,
                            child: Text(strings.wordLength),
                          ),
                          PopupMenuItem(
                            value: WordSort.difficulty,
                            child: Text(strings.estimatedDifficulty),
                          ),
                        ],
                        child: Chip(
                          avatar: const Icon(Icons.swap_vert_rounded, size: 18),
                          label: Text(switch (_sort) {
                            WordSort.custom => strings.custom,
                            WordSort.alphabetical => 'A–Z',
                            WordSort.length => strings.wordLength,
                            WordSort.difficulty => strings.estimatedDifficulty,
                          }),
                        ),
                      ),
                    ],
                  ),
                const SizedBox(height: 8),
                Expanded(
                  flex: 5,
                  child: _words.isEmpty
                      ? _EmptyList(theme: theme, strings: strings)
                      : ReorderableListView.builder(
                          buildDefaultDragHandles: false,
                          onReorderStart: (_) =>
                              unawaited(_haptics.dragStarted()),
                          proxyDecorator: (child, index, animation) =>
                              AnimatedBuilder(
                                animation: animation,
                                child: Material(
                                  color: Colors.transparent,
                                  elevation: 0,
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(
                                      itemRadius,
                                    ),
                                    child: DecoratedBox(
                                      decoration: BoxDecoration(
                                        borderRadius: BorderRadius.circular(
                                          itemRadius,
                                        ),
                                        boxShadow: [
                                          BoxShadow(
                                            color: theme.shadowColor.withValues(
                                              alpha: .16,
                                            ),
                                            blurRadius: 18,
                                            offset: const Offset(0, 7),
                                          ),
                                        ],
                                      ),
                                      child: child,
                                    ),
                                  ),
                                ),
                                builder: (context, proxy) => Transform.scale(
                                  scale: 1 + animation.value * .015,
                                  child: proxy,
                                ),
                              ),
                          itemCount: _words.length,
                          onReorderItem: (oldIndex, newIndex) {
                            if (oldIndex == newIndex) return;
                            setState(() {
                              final word = _words.removeAt(oldIndex);
                              _words.insert(newIndex, word);
                              _sort = WordSort.custom;
                            });
                            _emitWords();
                            unawaited(_haptics.itemReordered());
                          },
                          itemBuilder: (context, index) {
                            final word = _words[index];
                            return Dismissible(
                              key: ValueKey(word),
                              direction: DismissDirection.endToStart,
                              onDismissed: (_) {
                                setState(() => _words.remove(word));
                                _emitWords();
                              },
                              background: Container(
                                margin: const EdgeInsets.only(bottom: 8),
                                padding: const EdgeInsets.only(right: 24),
                                alignment: Alignment.centerRight,
                                decoration: BoxDecoration(
                                  color: scheme.error,
                                  borderRadius: BorderRadius.circular(
                                    itemRadius,
                                  ),
                                ),
                                child: Icon(
                                  Icons.delete_outline,
                                  color: scheme.onError,
                                ),
                              ),
                              child: LexoraGlassSurface(
                                margin: const EdgeInsets.only(bottom: 8),
                                borderRadius: BorderRadius.circular(itemRadius),
                                child: ListTile(
                                  contentPadding: const EdgeInsets.fromLTRB(
                                    14,
                                    4,
                                    6,
                                    4,
                                  ),
                                  leading: Container(
                                    width: 34,
                                    height: 34,
                                    alignment: Alignment.center,
                                    decoration: BoxDecoration(
                                      color: scheme.primary.withValues(
                                        alpha: .11,
                                      ),
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    child: Text(
                                      '${index + 1}',
                                      style: theme.textTheme.labelLarge
                                          ?.copyWith(
                                            color: scheme.primary,
                                            fontWeight: FontWeight.w700,
                                            fontFeatures: const [
                                              FontFeature.tabularFigures(),
                                            ],
                                          ),
                                    ),
                                  ),
                                  title: Text(
                                    word,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  subtitle: Text(
                                    '${strings.characters(word.replaceAll(' ', '').length)}'
                                    '${word.contains(' ') ? ' · ${strings.phrase}' : ''}',
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: scheme.onSurfaceVariant,
                                    ),
                                  ),
                                  trailing: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      IconButton(
                                        tooltip: strings.delete,
                                        icon: Icon(
                                          Icons.close_rounded,
                                          size: 18,
                                          color: scheme.onSurfaceVariant,
                                        ),
                                        onPressed: () {
                                          setState(() => _words.remove(word));
                                          _emitWords();
                                        },
                                      ),
                                      ReorderableDelayedDragStartListener(
                                        index: index,
                                        child: Padding(
                                          padding: const EdgeInsets.all(8),
                                          child: Icon(
                                            Icons.drag_indicator_rounded,
                                            color: scheme.onSurfaceVariant,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  String _fontSizeLabel(AppLocalizations strings, PdfFontSize value) =>
      switch (value) {
        PdfFontSize.small => strings.small,
        PdfFontSize.medium => strings.medium,
        PdfFontSize.large => strings.large,
      };

  String _exampleLabel(AppLocalizations strings, ExampleAmount value) =>
      switch (value) {
        ExampleAmount.none => strings.noExamples,
        ExampleAmount.one => strings.oneExample,
        ExampleAmount.upToThree => strings.upToThreeExamples,
      };

  void _emitWords() => widget.onWordsChanged?.call(List.unmodifiable(_words));

  bool _sameWords(List<String> left, List<String> right) {
    if (left.length != right.length) return false;
    for (var index = 0; index < left.length; index++) {
      if (left[index] != right[index]) return false;
    }
    return true;
  }
}

class _EmptyList extends StatelessWidget {
  const _EmptyList({required this.theme, required this.strings});
  final ThemeData theme;
  final AppLocalizations strings;

  @override
  Widget build(BuildContext context) => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          Icons.format_list_bulleted_add,
          size: 34,
          color: theme.colorScheme.outline,
        ),
        const SizedBox(height: 10),
        Text(strings.emptyTitle, style: theme.textTheme.titleSmall),
        const SizedBox(height: 4),
        Text(
          strings.emptyHint,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    ),
  );
}
