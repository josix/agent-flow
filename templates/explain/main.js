(function () {
  'use strict';

  // ── Prism integration ─────────────────────────────────────────────────
  // Prism's autoloader fetches grammars asynchronously and rewrites the code
  // element when one arrives, which destroys the .line spans. So wrap lines in
  // Prism's 'complete' hook, which runs after every pass. The hook is registered
  // here, synchronously, to catch Prism's own DOMContentLoaded pass too.
  if (window.Prism && window.Prism.hooks && typeof window.Prism.hooks.add === 'function') {
    window.Prism.hooks.add('complete', function (env) {
      if (!env || !env.element || typeof env.element.closest !== 'function') return;
      var panel = env.element.closest('.translator__code, .translation-code');
      if (!panel) return;
      wrapPreLines(panel);
      if (panel.repaintPin) panel.repaintPin();  // the new spans lost the pin
    });
  }

  /* ── Translator dual-pane ───────────────────────────────────────────── */
  function initTranslators() {
    var translators = document.querySelectorAll('[data-translator]');
    translators.forEach(function (translator) {
      var toggle = translator.querySelector('.translator__toggle, .translator-toggle');
      var codePanel = translator.querySelector('.translator__code, .translation-code');
      var englishPanel = translator.querySelector('.translator__english, .translation-english');
      if (!toggle || !codePanel || !englishPanel) return;

      // The explanation is visible by default.
      toggle.textContent = toggle.dataset.hideLabel || 'Hide English';

      // Code with a language class is wrapped by the Prism hook above;
      // anything else is wrapped now.
      var code = codePanel.querySelector('pre code');
      var hasLang = !!(code && code.className && /\blanguage-[\w-]+/.test(code.className));
      if (!hasLang || !window.Prism) {
        wrapPreLines(codePanel);
      }

      linkPanels(codePanel, englishPanel);

      toggle.addEventListener('click', function () {
        englishPanel.hidden = !englishPanel.hidden;
        toggle.textContent = englishPanel.hidden
          ? (toggle.dataset.showLabel || 'Show English')
          : (toggle.dataset.hideLabel || 'Hide English');
      });
    });
  }

  // Hovering or focusing a bullet lights its code lines, hovering a code line
  // lights its bullets, and clicking a bullet pins it. While a bullet is pinned,
  // hovering changes nothing.
  function linkPanels(codePanel, englishPanel) {
    var bullets = englishPanel.querySelectorAll('li[data-anchor]');
    var pinned = null;

    // Light lines from..to, plus one bullet, or every bullet covering the lines.
    function paint(from, to, bullet) {
      codePanel.querySelectorAll('.line').forEach(function (line) {
        var n = parseInt(line.dataset.line, 10);
        line.classList.toggle('is-highlighted', n >= from && n <= to);
      });
      bullets.forEach(function (li) {
        var range = parseRange(li.dataset.anchor);
        var covers = range.from <= to && range.to >= from;
        li.classList.toggle('is-highlighted', bullet ? li === bullet : covers);
      });
    }

    function paintBullet(li) {
      var range = parseRange(li.dataset.anchor);
      paint(range.from, range.to, li);
    }

    function settle() {
      if (pinned) paintBullet(pinned);
      else paint(0, 0, null);
    }

    function togglePin(li) {
      pinned = pinned === li ? null : li;
      bullets.forEach(function (item) {
        item.classList.toggle('is-pinned', item === pinned);
        item.setAttribute('aria-pressed', String(item === pinned));
      });
      settle();
    }

    codePanel.repaintPin = function () { if (pinned) settle(); };

    bullets.forEach(function (li) {
      li.setAttribute('role', 'button');
      li.setAttribute('tabindex', '0');
      li.setAttribute('aria-pressed', 'false');

      function preview() { if (!pinned) paintBullet(li); }
      li.addEventListener('mouseenter', preview);
      li.addEventListener('focus',      preview);
      li.addEventListener('mouseleave', settle);
      li.addEventListener('blur',       settle);
    });
    // Mark the first bullet at load, so readers see that bullets are interactive.
    if (bullets.length) bullets[0].classList.add('is-highlighted');

    codePanel.addEventListener('mouseover', function (e) {
      var line = e.target.closest('.line');
      if (!line || pinned) return;
      var n = parseInt(line.dataset.line, 10);
      paint(n, n, null);
    });
    codePanel.addEventListener('mouseleave', settle);

    englishPanel.addEventListener('click', function (e) {
      if (e.detail > 1) return;  // ignore double/triple clicks (text selection)
      if (e.target.closest('a, button')) return;
      var li = e.target.closest('li[data-anchor]');
      if (li) togglePin(li);
    });

    englishPanel.addEventListener('keydown', function (e) {
      if (e.key !== 'Enter' && e.key !== ' ') return;
      if (e.target.closest('a, button')) return;
      var li = e.target.closest('li[data-anchor]');
      if (!li) return;
      e.preventDefault();  // stop Space from scrolling the page
      togglePin(li);
    });
  }

  function wrapPreLines(panel) {
    var pre = panel.querySelector('pre');
    if (!pre) return;
    // Idempotency guard: skip if we've already wrapped this panel. Prism's
    // 'complete' hook can fire more than once per element (e.g. on re-
    // highlight); each invocation must be a no-op after the first.
    if (pre.querySelector('.line')) return;
    // After Prism runs, the <pre> typically contains a <code> element holding
    // a mix of TextNodes and ELEMENT_NODE token spans. Without a language
    // class, it's a single TextNode (or a <code> wrapping one). Descend into
    // <code> if present, else operate on <pre> directly.
    var source = pre.querySelector('code') || pre;
    var children = Array.prototype.slice.call(source.childNodes);

    var lines = [[]];
    function pushNode(node) { lines[lines.length - 1].push(node); }
    function newline() { lines.push([]); }

    for (var i = 0; i < children.length; i++) {
      var node = children[i];
      if (node.nodeType === 3 /* TEXT_NODE */) {
        var parts = node.nodeValue.split('\n');
        for (var p = 0; p < parts.length; p++) {
          if (p > 0) newline();
          if (parts[p].length > 0) {
            pushNode(document.createTextNode(parts[p]));
          }
        }
      } else if (node.nodeType === 1 /* ELEMENT_NODE */) {
        // Token spans typically don't contain '\n' (Prism splits them), but
        // be defensive: if textContent contains a newline, fall back to
        // recursive split.
        if (node.textContent.indexOf('\n') === -1) {
          pushNode(node.cloneNode(true));
        } else {
          // Rare path: clone and split by walking the element's own text.
          var elText = node.textContent.split('\n');
          for (var e = 0; e < elText.length; e++) {
            if (e > 0) newline();
            if (elText[e].length > 0) {
              var clone = node.cloneNode(false);
              clone.textContent = elText[e];
              pushNode(clone);
            }
          }
        }
      }
    }

    // Drop a trailing empty line caused by content ending in '\n'.
    if (lines.length > 0 && lines[lines.length - 1].length === 0) lines.pop();

    // Build replacement
    var frag = document.createDocumentFragment();
    for (var l = 0; l < lines.length; l++) {
      var span = document.createElement('span');
      span.className = 'line';
      span.dataset.line = String(l + 1);
      for (var n = 0; n < lines[l].length; n++) {
        span.appendChild(lines[l][n]);
      }
      frag.appendChild(span);
      if (l < lines.length - 1) {
        frag.appendChild(document.createTextNode('\n'));
      }
    }

    // Wipe original contents and install wrapped lines
    while (source.firstChild) source.removeChild(source.firstChild);
    source.appendChild(frag);
  }

  function parseRange(anchor) {
    if (!anchor) return { from: 0, to: 0 };
    var parts = anchor.split('-');
    var from = parseInt(parts[0], 10);
    var to = parts.length > 1 ? parseInt(parts[1], 10) : from;
    return { from: from, to: to };
  }

  /* ── Quiz primitive ──────────────────────────────────────────────────── */
  function initQuizzes() {
    var quizzes = document.querySelectorAll('[data-quiz]');
    quizzes.forEach(function (container, index) {
      var feedback = container.querySelector('.quiz-feedback');
      if (!feedback) return;
      feedback.setAttribute('aria-live', 'polite');

      // Radios with the same name form one group across the whole page, so two
      // modules that both use "quiz-1" would clear each other's answers.
      container.querySelectorAll('input[type="radio"]').forEach(function (input) {
        input.name = 'quiz-group-' + index;
      });

      container.addEventListener('change', function (e) {
        if (e.target.type !== 'radio') return;
        var chosen = e.target.value;
        var correct = chosen === container.getAttribute('data-correct');
        // getAttribute, because dataset turns data-feedback-incorrect-b into
        // feedbackIncorrectB and leaves data-feedback-incorrect-1 hyphenated.
        feedback.textContent = correct
          ? (container.getAttribute('data-feedback-correct') || 'Correct!')
          : (container.getAttribute('data-feedback-incorrect-' + chosen)
             || container.getAttribute('data-feedback-incorrect')
             || 'Not quite — try again.');
        feedback.dataset.state = correct ? 'correct' : 'incorrect';
      });
    });
  }

  /* ── Tooltip primitive (Task 7) ──────────────────────────────────────── */
  function initTooltips() {
    var triggers = document.querySelectorAll('.term-trigger');
    var activeTooltip = null;

    triggers.forEach(function (trigger) {
      var tipId = trigger.getAttribute('aria-describedby');
      if (!tipId) return;
      var tip = document.getElementById(tipId);
      if (!tip) return;

      function show() {
        if (activeTooltip && activeTooltip !== tip) {
          activeTooltip.hidden = true;
        }
        tip.hidden = false;
        activeTooltip = tip;
        positionTooltip(trigger, tip);
      }

      function hide() {
        tip.hidden = true;
        if (activeTooltip === tip) activeTooltip = null;
      }

      trigger.addEventListener('mouseenter', show);
      trigger.addEventListener('focus',      show);
      trigger.addEventListener('mouseleave', hide);
      trigger.addEventListener('blur',       hide);
    });

    document.addEventListener('keydown', function (e) {
      if (e.key === 'Escape' && activeTooltip) {
        activeTooltip.hidden = true;
        activeTooltip = null;
      }
    });
  }

  function positionTooltip(trigger, tip) {
    var rect = trigger.getBoundingClientRect();
    tip.style.position = 'fixed';
    tip.style.left = (rect.left + rect.width / 2) + 'px';
    tip.style.top  = (rect.top - 8) + 'px';
    tip.style.transform = 'translate(-50%, -100%)';
  }

  /* ── TOC + progress (Task 10) ────────────────────────────────────────── */
  function initToc() {
    var screens = document.querySelectorAll('.screen');
    var nav = document.querySelector('.screen-toc');
    if (!nav || screens.length === 0) return;

    nav.hidden = false;

    var ol = document.createElement('ol');
    screens.forEach(function (screen, i) {
      if (!screen.id) screen.id = 'screen-' + (i + 1);
      var title = screen.querySelector('.screen__title');
      var label = title ? title.textContent : ('Screen ' + (i + 1));
      var li = document.createElement('li');
      var a  = document.createElement('a');
      a.href = '#' + screen.id;
      a.textContent = label;
      a.title = label;
      li.appendChild(a);
      ol.appendChild(li);
    });

    nav.appendChild(ol);

    if ('IntersectionObserver' in window) {
      var items = ol.querySelectorAll('li');
      var observer = new IntersectionObserver(function (entries) {
        entries.forEach(function (entry) {
          if (entry.intersectionRatio < 0.5) return;
          var id = entry.target.id;
          items.forEach(function (li) {
            var href = li.querySelector('a').getAttribute('href');
            li.classList.toggle('is-active', href === '#' + id);
          });
        });
      }, { threshold: 0.5 });

      screens.forEach(function (screen) { observer.observe(screen); });
    }
  }

  /* ── File-ref click-to-copy (Task 13) ────────────────────────────────── */
  function initFileRefs() {
    var pattern = /\b([\w.\/-]+\.(?:py|ts|tsx|js|md|sh|html|css|json|yaml|yml)):(\d+)(?:-\d+)?\b/g;
    var zones = document.querySelectorAll('.screen__body, .references');

    zones.forEach(function (zone) {
      walkTextNodes(zone, function (node) {
        // Mermaid needs its source untouched, and a button inside another control
        // (including one made by an outer zone) breaks both.
        if (node.parentElement.closest('.mermaid, a, button, label, .term-tooltip')) return;
        var text = node.nodeValue;
        if (!pattern.test(text)) return;
        pattern.lastIndex = 0;

        var frag = document.createDocumentFragment();
        var last = 0;
        var m;
        while ((m = pattern.exec(text)) !== null) {
          if (m.index > last) {
            frag.appendChild(document.createTextNode(text.slice(last, m.index)));
          }
          var btn = document.createElement('button');
          btn.className = 'file-ref';
          btn.type = 'button';
          btn.dataset.ref = m[0];
          btn.textContent = m[0];
          btn.addEventListener('click', copyFileRef);
          frag.appendChild(btn);
          last = m.index + m[0].length;
        }
        if (last < text.length) {
          frag.appendChild(document.createTextNode(text.slice(last)));
        }
        node.parentNode.replaceChild(frag, node);
      });
    });
  }

  function walkTextNodes(root, cb) {
    var walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT, null, false);
    var nodes = [];
    var node;
    while ((node = walker.nextNode())) nodes.push(node);
    nodes.forEach(cb);
  }

  function copyFileRef(e) {
    var btn = e.currentTarget;
    var ref = btn.dataset.ref;
    var pill = document.createElement('div');
    pill.className = 'copied-pill';
    pill.textContent = 'Copied: ' + ref;
    document.body.appendChild(pill);
    setTimeout(function () {
      if (pill.parentNode) pill.parentNode.removeChild(pill);
    }, 1400);

    if (navigator.clipboard && navigator.clipboard.writeText) {
      navigator.clipboard.writeText(ref).catch(function () { fallbackCopy(ref); });
    } else {
      fallbackCopy(ref);
    }
  }

  function fallbackCopy(text) {
    var ta = document.createElement('textarea');
    ta.value = text;
    ta.style.position = 'fixed';
    ta.style.opacity = '0';
    document.body.appendChild(ta);
    ta.focus();
    ta.select();
    try { document.execCommand('copy'); } catch (e) { /* silent */ }
    document.body.removeChild(ta);
  }

  /* ── Boot ────────────────────────────────────────────────────────────── */
  function init() {
    initTranslators();
    initQuizzes();
    initTooltips();
    initToc();
    initFileRefs();
  }

  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', init);
  } else {
    init();
  }
}());
