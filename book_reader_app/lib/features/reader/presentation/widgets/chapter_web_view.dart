import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

class ChapterWebView extends StatefulWidget {
  final String html;
  final int initialPage;
  final int initialCharOffset;
  final void Function(int page, int total, int charOffset)? onPageChanged;
  final void Function()? onReachedStart;
  final void Function()? onReachedEnd;
  final VoidCallback? onCenterTap;
  final void Function(ChapterWebViewState state)? onReady;

  const ChapterWebView({
    super.key,
    required this.html,
    this.initialPage = 0,
    this.initialCharOffset = 0,
    this.onPageChanged,
    this.onReachedStart,
    this.onReachedEnd,
    this.onCenterTap,
    this.onReady,
  });

  @override
  State<ChapterWebView> createState() => ChapterWebViewState();
}

class ChapterWebViewState extends State<ChapterWebView> {
  InAppWebViewController? _controller;
  bool _ready = false;

  bool get isReady => _ready;

  Future<bool> goNext() async {
    if (!_ready) return false;
    final r = await _controller?.evaluateJavascript(source: 'goNext()');
    return r == true;
  }

  Future<bool> goPrev() async {
    if (!_ready) return false;
    final r = await _controller?.evaluateJavascript(source: 'goPrev()');
    return r == true;
  }

  Future<void> goToPage(int page) async {
    if (!_ready) return;
    await _controller?.evaluateJavascript(source: 'goToPage($page)');
  }

  Future<void> goToCharOffset(int offset) async {
    if (!_ready) return;
    await _controller?.evaluateJavascript(
      source: 'goToCharOffset($offset)',
    );
  }

  Future<int?> getCharOffset() async {
    if (!_ready) return null;
    final r = await _controller?.evaluateJavascript(
      source: '(function(){'
          'var s=document.getElementById("scroller");'
          'if(!s)return 0;'
          'return getCharOffset();'
          '})()',
    );
    return (r is num) ? r.toInt() : null;
  }

  Future<void> setFontSize(double px) async {
    if (!_ready) return;
    await _controller?.evaluateJavascript(source: 'setFontSize($px)');
  }

  Future<void> setLineHeight(double lh) async {
    if (!_ready) return;
    await _controller?.evaluateJavascript(source: 'setLineHeight($lh)');
  }

  Future<void> setTheme(String fg, String bg) async {
    if (!_ready) return;
    await _controller?.evaluateJavascript(source: "setTheme('$fg', '$bg')");
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        InAppWebView(
          initialData: InAppWebViewInitialData(
            data: widget.html,
            baseUrl: WebUri('file:///android_asset/'),
          ),
          initialSettings: InAppWebViewSettings(
            transparentBackground: true,
            allowFileAccess: true,
            allowFileAccessFromFileURLs: true,
            allowUniversalAccessFromFileURLs: true,
            supportZoom: false,
            javaScriptEnabled: true,
            disableContextMenu: true,
            disableLongPressContextMenuOnLinks: true,
          ),
          onConsoleMessage: (controller, message) {
            debugPrint('[JS] ${message.messageLevel.toNativeValue()}: ${message.message}');
          },
          onWebViewCreated: (controller) {
            _controller = controller;
            controller.addJavaScriptHandler(
              handlerName: 'onPageChanged',
              callback: (args) {
                if (args.length < 3) return;
                widget.onPageChanged?.call(
                  args[0] as int,
                  args[1] as int,
                  args[2] as int,
                );
              },
            );
            controller.addJavaScriptHandler(
              handlerName: 'onReachedStart',
              callback: (_) => widget.onReachedStart?.call(),
            );
            controller.addJavaScriptHandler(
              handlerName: 'onReachedEnd',
              callback: (_) => widget.onReachedEnd?.call(),
            );
          },
          onLoadStop: (controller, url) async {
            if (widget.initialCharOffset > 0) {
              await controller.evaluateJavascript(
                source: 'goToCharOffset(${widget.initialCharOffset})',
              );
            } else if (widget.initialPage > 0) {
              await controller.evaluateJavascript(
                source: 'goToPage(${widget.initialPage})',
              );
            }

            try {
              final info = await controller.evaluateJavascript(source: '''
                (function() {
                  var s = document.getElementById('scroller');
                  if (!s) return JSON.stringify({ error: 'no #scroller' });
                  return JSON.stringify({
                    pages: Math.ceil(s.scrollWidth / window.innerWidth),
                    scrollWidth: s.scrollWidth,
                    innerWidth: window.innerWidth,
                    blocks: document.querySelectorAll('p, h2, blockquote, .empty, img').length,
                  });
                })()
              ''');
              debugPrint('[WebView state] $info');
            } catch (e) {
              debugPrint('[WebView state] ERROR: $e');
            }
            _ready = true;
            widget.onReady?.call(this);
            if (mounted) setState(() {});
          },
        ),

        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onHorizontalDragEnd: (details) {
              final v = details.primaryVelocity ?? 0;
              if (v < -50) {
                goNext();
              } else if (v > 50) {
                goPrev();
              }
            },
          ),
        ),

        Positioned.fill(
          child: Row(
            children: [
              Expanded(
                flex: 2,
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onTap: goPrev,
                ),
              ),
              Expanded(
                flex: 6,
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onTap: widget.onCenterTap,
                ),
              ),
              Expanded(
                flex: 2,
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onTap: goNext,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}