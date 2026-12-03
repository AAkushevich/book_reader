import 'package:book_reader_app/features/reader/domain/entities/book_block.dart';

/// Генерирует HTML для одной главы с CSS columns для горизонтальной пагинации.
class HtmlGenerator {
  static String generate(
      List<BookBlock> blocks, {
        required double fontSize,
        required double lineHeight,
        String fontFamily = 'Georgia',
        String textColor = '#000000',
        String backgroundColor = '#FFFFFF',
        String language = 'ru',
      }) {
    final body = blocks.map(_blockToHtml).join('\n');

    return '''
<!DOCTYPE html>
<html lang="$language">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=no">
<style>
  ${_css(fontSize, lineHeight, fontFamily, textColor, backgroundColor)}
</style>
</head>
<body>
<div id="scroller">
$body
</div>
<script>
${_js()}
</script>
</body>
</html>
''';
  }

  static String _blockToHtml(BookBlock block) {
    final safe = _escape(block.text);
    switch (block.type) {
      case BlockType.paragraph:
        return '<p>$safe</p>';
      case BlockType.title:
        return '<h2>$safe</h2>';
      case BlockType.epigraph:
        return '<blockquote>$safe</blockquote>';
      case BlockType.emptyLine:
        return '<div class="empty"></div>';
      case BlockType.image:
        if (block.imagePath == null) return '';
        return '<img src="file://${block.imagePath}" />';
    }
  }

  static String _escape(String s) {
    return s
        .replaceAll('&', '&amp;')
        .replaceAll('<', '&lt;')
        .replaceAll('>', '&gt;')
        .replaceAll('"', '&quot;');
  }

  static String _css(
      double fontSize,
      double lineHeight,
      String fontFamily,
      String textColor,
      String backgroundColor,
      ) {
    return '''
:root {
  --font-size: ${fontSize}px;
  --line-height: $lineHeight;
  --font-family: $fontFamily;
  --text-color: $textColor;
  --bg-color: $backgroundColor;
}
* { box-sizing: border-box; }
html, body {
  margin: 0;
  padding: 0;
  height: 100vh;
  overflow: hidden;
  background: var(--bg-color);
  color: var(--text-color);
  -webkit-user-select: none;
  user-select: none;
  -webkit-tap-highlight-color: transparent;
}
#scroller {
  height: 100vh;
  width: 100vw;
  box-sizing: border-box;
  padding-top: 40px;
  padding-bottom: 20px;
  column-width: 100vw;
  column-gap: 0;
  column-fill: auto;
  overflow-x: auto;
  overflow-y: hidden;
  -webkit-overflow-scrolling: touch;
  scroll-snap-type: x mandatory;
}
p, h2, blockquote {
  padding-left: 20px;
  padding-right: 20px;
  font-family: var(--font-family), Georgia, serif;
  font-size: var(--font-size);
  line-height: var(--line-height);
  text-align: justify;
  hyphens: auto;
  -webkit-hyphens: auto;
  text-indent: 1.5em;
  margin: 0;
  orphans: 3;
  widows: 3;
}
h2 {
  font-size: calc(var(--font-size) * 1.4);
  font-weight: bold;
  text-align: center;
  text-indent: 0;
  padding-top: 20px;
  padding-bottom: 10px;
  break-before: column;
  break-after: avoid;
}
blockquote {
  font-style: italic;
  text-indent: 0;
  padding-left: 2em;
  padding-right: 2em;
  margin: 0.5em 0;
}
.empty {
  height: calc(var(--font-size) * var(--line-height));
}
img {
  max-width: calc(100vw - 40px);
  max-height: 70vh;
  display: block;
  margin: 1em auto;
  break-inside: avoid;
}
''';
  }

  static String _js() {
    return '''
(function() {
  const scroller = document.getElementById('scroller');
  const W = () => window.innerWidth;

  function currentPage() {
    return Math.round(scroller.scrollLeft / W());
  }
  function totalPages() {
    return Math.max(1, Math.ceil(scroller.scrollWidth / W()));
  }

  // Суммарная длина textContent всех блоков ДО первого блока,
  // который виден на текущей странице.
  // Позиция в символах, не зависит от шрифта и вёрстки.
  function getCharOffset() {
    const pageLeft = scroller.scrollLeft;
    const blocks = scroller.querySelectorAll('p, h2, blockquote, .empty, img');
    let acc = 0;
    for (let i = 0; i < blocks.length; i++) {
      const el = blocks[i];
      // offsetLeft относительно scroller
      const elLeft = el.offsetLeft;
      if (elLeft >= pageLeft - 1) {
        // этот блок начинается на текущей или следующей странице —
        // возвращаем сумму длин всех блоков до него
        return acc;
      }
      const text = el.textContent || '';
      acc += text.length;
    }
    return acc;
  }

  function goToCharOffset(target) {
    const blocks = scroller.querySelectorAll('p, h2, blockquote, .empty, img');
    let acc = 0;
    for (let i = 0; i < blocks.length; i++) {
      const el = blocks[i];
      const text = el.textContent || '';
      if (acc + text.length > target) {
        // прокручиваем к первой странице, на которой начинается этот блок
        const targetPage = Math.floor(el.offsetLeft / W());
        scroller.scrollTo({ left: targetPage * W(), behavior: 'auto' });
        return;
      }
      acc += text.length;
    }
    // дошли до конца — значит target за пределами, прокрутим в начало
    if (target <= 0) scroller.scrollTo({ left: 0, behavior: 'auto' });
  }

  let lastReportedPage = -1;
  let lastReportedTotal = -1;
  let lastReportedOffset = -1;
  let scrollTimeout = null;

  function report() {
    const p = currentPage();
    const t = totalPages();
    const c = getCharOffset();
    if (p === lastReportedPage && t === lastReportedTotal && c === lastReportedOffset) return;
    lastReportedPage = p;
    lastReportedTotal = t;
    lastReportedOffset = c;
    try {
      window.flutter_inappwebview?.callHandler('onPageChanged', p, t, c);
      if (p === 0) window.flutter_inappwebview?.callHandler('onReachedStart');
      else if (p === t - 1) window.flutter_inappwebview?.callHandler('onReachedEnd');
    } catch (e) {}
  }

  scroller.addEventListener('scroll', () => {
    if (scrollTimeout) clearTimeout(scrollTimeout);
    scrollTimeout = setTimeout(report, 80);
  }, { passive: true });

  window.goNext = function() {
    const t = totalPages();
    const p = currentPage();
    if (p >= t - 1) return false;
    scroller.scrollTo({ left: (p + 1) * W(), behavior: 'smooth' });
    return true;
  };
  window.goPrev = function() {
    const p = currentPage();
    if (p <= 0) return false;
    scroller.scrollTo({ left: (p - 1) * W(), behavior: 'smooth' });
    return true;
  };
  window.goToPage = function(p) {
    scroller.scrollTo({ left: p * W(), behavior: 'auto' });
  };
  window.goToCharOffset = goToCharOffset;
  window.getPageInfo = function() {
    return { page: currentPage(), total: totalPages(), offset: getCharOffset() };
  };
  window.setFontSize = function(px) {
    document.documentElement.style.setProperty('--font-size', px + 'px');
    requestAnimationFrame(report);
  };
  window.setLineHeight = function(lh) {
    document.documentElement.style.setProperty('--line-height', lh);
    requestAnimationFrame(report);
  };
  window.setTheme = function(fg, bg) {
    document.documentElement.style.setProperty('--text-color', fg);
    document.documentElement.style.setProperty('--bg-color', bg);
  };

  requestAnimationFrame(() => setTimeout(report, 100));
})();
''';
  }
}