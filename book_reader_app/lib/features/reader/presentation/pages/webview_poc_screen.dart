import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:book_reader_app/core/theme/app_fonts.dart';
import 'package:book_reader_app/features/reader/data/html/html_generator.dart';
import 'package:book_reader_app/features/reader/data/parsers/book_text_extractor.dart';
import 'package:book_reader_app/features/reader/domain/entities/reading_progress.dart';
import 'package:book_reader_app/features/reader/domain/repositories/reader_repository.dart';
import 'package:book_reader_app/features/reader/presentation/providers/reader_provider.dart';
import 'package:book_reader_app/features/reader/presentation/widgets/chapter_web_view.dart';

class WebViewPocScreen extends ConsumerStatefulWidget {
  final String filePath;
  final String bookTitle;

  const WebViewPocScreen({
    super.key,
    required this.filePath,
    required this.bookTitle,
  });

  @override
  ConsumerState<WebViewPocScreen> createState() => _WebViewPocScreenState();
}

class _WebViewPocScreenState extends ConsumerState<WebViewPocScreen>
    with WidgetsBindingObserver {
  // ─── Состояние контента ───
  String? _html;
  String? _error;
  bool _isLoading = true;

  // ─── UI-состояние ───
  bool _showControls = false;
  int _selectedTab = 1;
  int _currentPage = 0;
  int _totalPages = 0;
  int _themeIndex = 0;
  double _fontSize = 16;
  bool _showProgressAsPercent = false;

  // ─── Позиция в тексте ───
  // charOffset = сколько символов текста до текущей страницы.
  // Не зависит от шрифта/размера — переживает любые настройки.
  int _currentCharOffset = 0;
  int _initialCharOffset = 0;
  int _initialPage = 0;

  // ─── Прогресс чтения ───
  late ReaderRepository _repo;
  ReadingProgress? _progress;
  Timer? _saveTimer;

  final GlobalKey<ChapterWebViewState> _webViewKey = GlobalKey();

  static const _themes = [
    (fg: '#000000', bg: '#FFFFFF'),
    (fg: '#5B4636', bg: '#F4ECD8'),
    (fg: '#E0E0E0', bg: '#2C2C2C'),
    (fg: '#CCCCCC', bg: '#000000'),
  ];

  Color get _bgColor {
    final hex = _themes[_themeIndex].bg.substring(1);
    return Color(int.parse('FF$hex', radix: 16));
  }

  Color get _fgColor {
    final hex = _themes[_themeIndex].fg.substring(1);
    return Color(int.parse('FF$hex', radix: 16));
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _saveTimer?.cancel();
    _saveProgress();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      _saveProgress();
    }
  }

  Future<void> _load() async {
    _repo = ref.read(readerRepositoryProvider);

    try {
      // ─── Прогресс ───
      final existing = await _repo.loadProgress(widget.filePath);
      final progress = existing ?? ReadingProgress.initial(widget.filePath);
      _progress = progress;
      _themeIndex = progress.themeIndex;
      _fontSize = progress.fontSize;
      _initialPage = progress.currentPageIndex;
      _initialCharOffset = progress.charOffset;
      _currentCharOffset = progress.charOffset;
      _currentPage = _initialPage;

      print('📖 progress loaded: '
          'page=$_initialPage, '
          'charOffset=$_initialCharOffset, '
          'theme=$_themeIndex, size=$_fontSize');

      // ─── Контент ───
      final sw = Stopwatch()..start();
      final content = await BookTextExtractor().extract(widget.filePath);
      print('⏱ parse: ${sw.elapsedMilliseconds} ms, '
          'blocks: ${content.blocks.length}');

      if (content.blocks.isEmpty) {
        throw Exception('no blocks');
      }

      final endBlock = content.blocks.length < 500
          ? content.blocks.length
          : 500;
      final chapterBlocks = content.blocks.sublist(0, endBlock);

      // ─── HTML с сохранёнными настройками ───
      final genSw = Stopwatch()..start();
      final html = HtmlGenerator.generate(
        chapterBlocks,
        fontSize: _fontSize,
        lineHeight: 1.5,
        fontFamily: 'Georgia',
        textColor: _themes[_themeIndex].fg,
        backgroundColor: _themes[_themeIndex].bg,
      );
      print('⏱ html gen: ${genSw.elapsedMilliseconds} ms, '
          'blocks: ${chapterBlocks.length}, size: ${html.length} bytes');

      if (mounted) {
        setState(() {
          _html = html;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString();
          _isLoading = false;
        });
      }
    }
  }

  void _scheduleSave() {
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 500), _saveProgress);
  }

  Future<void> _saveProgress() async {
    if (_progress == null) return;
    final updated = _progress!.copyWith(
      currentPageIndex: _currentPage,
      charOffset: _currentCharOffset,
      themeIndex: _themeIndex,
      fontSize: _fontSize,
      lastReadAt: DateTime.now(),
    );
    _progress = updated;
    try {
      await _repo.saveProgress(updated);
      print('💾 saved: page=$_currentPage, '
          'charOffset=$_currentCharOffset, '
          'theme=$_themeIndex, size=$_fontSize');
    } catch (e) {
      print('❌ save failed: $e');
    }
  }

  Future<void> _changeTheme(int index) async {
    if (index == _themeIndex) return;
    setState(() => _themeIndex = index);
    await _webViewKey.currentState?.setTheme(
      _themes[index].fg,
      _themes[index].bg,
    );
    _scheduleSave();
  }

  Future<void> _changeFontSize(double newSize) async {
    final clamped = newSize.clamp(12.0, 32.0);
    if (clamped == _fontSize) return;
    setState(() => _fontSize = clamped);
    await _webViewKey.currentState?.setFontSize(clamped);

    // После пересчёта вёрстки позиция в пикселях сдвинулась —
    // спрашиваем актуальный charOffset у WebView.
    final newOffset = await _webViewKey.currentState?.getCharOffset();
    if (newOffset != null) {
      _currentCharOffset = newOffset;
      _initialCharOffset = newOffset;
    }
    _scheduleSave();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _bgColor,
      extendBodyBehindAppBar: true,
      appBar: _showControls ? _buildAppBar() : null,
      body: Stack(
        children: [
          GestureDetector(
            onTap: () {
              if (_showControls) setState(() => _showControls = false);
            },
            child: Stack(
              children: [
                SafeArea(
                  top: false,
                  bottom: false,
                  child: _isLoading
                      ? Center(
                    child: CircularProgressIndicator(color: _fgColor),
                  )
                      : _error != null
                      ? Center(
                    child: Text(
                      _error!,
                      style: TextStyle(color: _fgColor),
                    ),
                  )
                      : _html == null
                      ? const SizedBox.shrink()
                      : ChapterWebView(
                    key: _webViewKey,
                    html: _html!,
                    initialPage: _initialPage,
                    initialCharOffset: _initialCharOffset,
                    onPageChanged: (p, t, charOffset) {
                      setState(() {
                        _currentPage = p;
                        _totalPages = t;
                        _currentCharOffset = charOffset;
                      });
                      _scheduleSave();
                    },
                    onReachedStart: () =>
                        debugPrint('⟵ START'),
                    onReachedEnd: () => debugPrint('END ⟶'),
                    onCenterTap: () {
                      setState(
                            () => _showControls = !_showControls,
                      );
                    },
                  ),
                ),
                if (!_showControls && _totalPages > 0)
                  _buildProgressIndicator(),
              ],
            ),
          ),
          if (_showControls) _buildBottomPanel(),
        ],
      ),
    );
  }

  PreferredSizeWidget _buildAppBar() {
    final iconColor = _fgColor.withOpacity(0.85);
    return AppBar(
      backgroundColor: Colors.transparent,
      elevation: 0,
      leading: IconButton(
        icon: Icon(Icons.arrow_back, color: iconColor, size: 28),
        onPressed: () => Navigator.pop(context),
      ),
      actions: [
        IconButton(
          icon: Icon(Icons.search, color: iconColor, size: 28),
          onPressed: () {},
        ),
      ],
    );
  }

  Widget _buildProgressIndicator() {
    final currentPage = _currentPage + 1;
    return Positioned(
      bottom: 16,
      left: 0,
      right: 0,
      child: GestureDetector(
        onTap: () => setState(
              () => _showProgressAsPercent = !_showProgressAsPercent,
        ),
        child: Center(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            decoration: BoxDecoration(
              color: _bgColor.withOpacity(0.85),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              _showProgressAsPercent
                  ? '${((currentPage / _totalPages) * 100).round()}%'
                  : '$currentPage из $_totalPages',
              style: TextStyle(
                color: _fgColor.withOpacity(0.6),
                fontSize: 12,
                fontFamily: AppFonts.comfortaa,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildBottomPanel() {
    return Positioned(
      bottom: 0,
      left: 0,
      right: 0,
      child: Container(
        decoration: const BoxDecoration(
          color: Color(0xFF1A1A2E),
          borderRadius: BorderRadius.only(
            topLeft: Radius.circular(16),
            topRight: Radius.circular(16),
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black54,
              blurRadius: 10,
              offset: Offset(0, -2),
            ),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Row(
                children: [
                  Expanded(
                    child: GestureDetector(
                      onTap: () => setState(() => _selectedTab = 0),
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        decoration: BoxDecoration(
                          color: _selectedTab == 0
                              ? const Color(0xFF252547)
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              Icons.menu_book_outlined,
                              color: _selectedTab == 0
                                  ? const Color(0xFF6C63FF)
                                  : Colors.grey,
                              size: 20,
                            ),
                            const SizedBox(width: 8),
                            Text(
                              'СОДЕРЖАНИЕ',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: _selectedTab == 0
                                    ? FontWeight.w600
                                    : FontWeight.w400,
                                color: _selectedTab == 0
                                    ? const Color(0xFF6C63FF)
                                    : Colors.grey,
                                letterSpacing: 0.5,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: GestureDetector(
                      onTap: () => setState(() => _selectedTab = 1),
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        decoration: BoxDecoration(
                          color: _selectedTab == 1
                              ? const Color(0xFF252547)
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              Icons.tune,
                              color: _selectedTab == 1
                                  ? const Color(0xFF6C63FF)
                                  : Colors.grey,
                              size: 20,
                            ),
                            const SizedBox(width: 8),
                            Text(
                              'НАСТРОЙКИ',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: _selectedTab == 1
                                    ? FontWeight.w600
                                    : FontWeight.w400,
                                color: _selectedTab == 1
                                    ? const Color(0xFF6C63FF)
                                    : Colors.grey,
                                letterSpacing: 0.5,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 1, color: Color(0xFF2A2A4A)),
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 200),
              child: _selectedTab == 0
                  ? _buildContentTab()
                  : _buildSettingsTab(),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildContentTab() {
    final totalPages = _totalPages;
    final currentPage = _currentPage + 1;
    final progressPercent =
    totalPages > 0 ? ((currentPage / totalPages) * 100).round() : 0;

    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  widget.bookTitle,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 12),
              GestureDetector(
                onTap: () {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Оглавление — в Фазе 2'),
                      duration: Duration(seconds: 1),
                    ),
                  );
                },
                child: Container(
                  padding:
                  const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: const Color(0xFF252547),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: const [
                      Icon(Icons.list, color: Color(0xFF6C63FF), size: 18),
                      SizedBox(width: 6),
                      Text(
                        'Оглавление',
                        style: TextStyle(color: Colors.white, fontSize: 12),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: totalPages > 0 ? currentPage / totalPages : 0,
              backgroundColor: const Color(0xFF2A2A4A),
              valueColor:
              const AlwaysStoppedAnimation<Color>(Color(0xFFFF4081)),
              minHeight: 4,
            ),
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                '$progressPercent%',
                style: const TextStyle(
                  color: Colors.grey,
                  fontSize: 13,
                  fontFamily: AppFonts.comfortaa,
                ),
              ),
              Text(
                '$currentPage из $totalPages',
                style: const TextStyle(color: Colors.grey, fontSize: 13),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSettingsTab() {
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              _buildThemeCircle(const Color(0xFFFFFFFF), _themeIndex == 0, 0),
              _buildThemeCircle(const Color(0xFFF4ECD8), _themeIndex == 1, 1),
              _buildThemeCircle(const Color(0xFF2C2C2C), _themeIndex == 2, 2),
              _buildThemeCircle(const Color(0xFF000000), _themeIndex == 3, 3),
            ],
          ),
          const SizedBox(height: 24),
          GestureDetector(
            onTap: () {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text('Смена шрифта — в Фазе 4'),
                  duration: Duration(seconds: 1),
                ),
              );
            },
            child: const Text(
              'PTSERIF',
              style: TextStyle(
                color: Colors.white,
                fontSize: 24,
                fontWeight: FontWeight.w300,
                letterSpacing: 2,
              ),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: List.generate(3, (index) {
              return Container(
                width: 6,
                height: 6,
                margin: const EdgeInsets.symmetric(horizontal: 3),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: index == 0
                      ? const Color(0xFF6C63FF)
                      : Colors.grey,
                ),
              );
            }),
          ),
          const SizedBox(height: 24),
          Row(
            children: [
              Expanded(
                child: _buildSettingButton(
                  icon: Icons.text_fields,
                  label: 'Размер',
                  onTap: _showFontSizeDialog,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _buildSettingButton(
                  icon: Icons.border_all,
                  label: 'Поля',
                  onTap: () {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Поля — в Фазе 4'),
                        duration: Duration(seconds: 1),
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _buildSettingButton(
                  icon: Icons.format_line_spacing,
                  label: 'Строки',
                  onTap: () {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Строки — в Фазе 4'),
                        duration: Duration(seconds: 1),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
        ],
      ),
    );
  }

  Widget _buildThemeCircle(Color color, bool isSelected, int index) {
    return GestureDetector(
      onTap: () => _changeTheme(index),
      child: Container(
        width: 50,
        height: 50,
        decoration: BoxDecoration(
          color: color,
          shape: BoxShape.circle,
          border: Border.all(
            color: isSelected
                ? const Color(0xFF6C63FF)
                : Colors.grey.withOpacity(0.3),
            width: isSelected ? 3 : 1,
          ),
        ),
        child: isSelected
            ? const Icon(Icons.check, color: Colors.black, size: 24)
            : null,
      ),
    );
  }

  Widget _buildSettingButton({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 16),
        decoration: BoxDecoration(
          color: const Color(0xFF252547),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          children: [
            Icon(icon, color: const Color(0xFF6C63FF), size: 28),
            const SizedBox(height: 8),
            Text(
              label,
              style: const TextStyle(color: Colors.white, fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }

  void _showFontSizeDialog() {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: const Color(0xFF1A1A2E),
        title: const Text(
          'Размер шрифта',
          style: TextStyle(color: Colors.white),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '${_fontSize.round()}',
              style: const TextStyle(color: Colors.white, fontSize: 32),
            ),
            const SizedBox(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                IconButton(
                  icon: const Icon(Icons.remove, color: Colors.white),
                  onPressed: () => _changeFontSize(_fontSize - 1),
                ),
                const SizedBox(width: 32),
                IconButton(
                  icon: const Icon(Icons.add, color: Colors.white),
                  onPressed: () => _changeFontSize(_fontSize + 1),
                ),
              ],
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text(
              'Закрыть',
              style: TextStyle(color: Color(0xFF6C63FF)),
            ),
          ),
        ],
      ),
    );
  }
}