#!/usr/bin/env python3
"""Browser tests for templates/explain/main.js. They load a small page in
headless Chrome, drive it with DOM events, and read the results back. No
network needed. Skipped when no Chrome is installed (set CHROME to point at
one). Run by scripts/validate-plugin.sh."""

import json
import os
import pathlib
import re
import shutil
import signal
import subprocess
import tempfile
import time
import unittest

MAIN_JS = pathlib.Path(__file__).resolve().parents[2] / 'templates/explain/main.js'

BODY = '''
<nav class="screen-toc" hidden></nav>
<section class="screen"><div class="screen__body">
  <pre class="mermaid">graph TD; A["src/a.js:10"] --> B</pre>
  <p class="references" id="refs">Source: <code>src/a.js:1-4</code></p>
  <p>The <button class="term-trigger" aria-describedby="tip">src/b.js:5</button>
    <span id="tip" class="term-tooltip" hidden>see src/c.js:6</span></p>
  <div data-translator>
    <div class="translator__code"><pre><code>one
two
three
four</code></pre></div>
    <div class="translator__english"><ol>
      <li data-anchor="1-2" id="b1">first</li><li data-anchor="3-4" id="b2">second</li>
    </ol></div>
    <button class="translator__toggle" data-show-label="Show" data-hide-label="Hide"></button>
  </div>
  <fieldset data-quiz data-correct="b" id="q1" data-feedback-correct="yes"
            data-feedback-incorrect="general" data-feedback-incorrect-a="about a"
            data-feedback-incorrect-1="about 1">
    <input type="radio" name="same" value="a"><input type="radio" name="same" value="b">
    <input type="radio" name="same" value="1"><input type="radio" name="same" value="z">
    <div class="quiz-feedback"></div>
  </fieldset>
  <fieldset data-quiz data-correct="a" id="q2">
    <input type="radio" name="same" value="a"><input type="radio" name="same" value="b">
    <div class="quiz-feedback"></div>
  </fieldset>
</div></section>
'''

# Runs after main.js has wired up the page.
PROBE = '''
var out = {};
function $(s) { return document.querySelector(s); }
function fire(el, type, bubbles) {
  el.dispatchEvent(new MouseEvent(type, {bubbles: !!bubbles, cancelable: true}));
}
function line(n) { return $('.line[data-line="' + n + '"]'); }
function lit() {
  return Array.from(document.querySelectorAll('.line.is-highlighted, li.is-highlighted'))
    .map(function (e) { return e.id || e.dataset.line; }).join(' ');
}
function answer(quiz, value) {
  var input = $(quiz + ' input[value="' + value + '"]');
  input.checked = true;
  input.dispatchEvent(new Event('change', {bubbles: true}));
  return $(quiz + ' .quiz-feedback').textContent;
}
function run() {
  out.atLoad = lit();

  fire(line(1), 'mouseover', true);
  fire(line(2), 'mouseover', true);
  fire(line(3), 'mouseover', true);
  out.hoverLines = lit();
  fire($('.translator__code'), 'mouseleave');
  out.afterLeave = lit();

  fire($('#b1'), 'mouseenter');
  out.hoverBullet = lit();
  fire($('#b1'), 'click', true);
  fire($('#b1'), 'mouseleave');
  out.pinnedAfterLeave = lit();
  fire($('#b2'), 'mouseenter');
  fire(line(4), 'mouseover', true);
  out.pinnedHoverOther = lit();
  fire($('#b2'), 'mouseleave');
  out.pressed = $('#b1').getAttribute('aria-pressed') + ' ' + $('#b2').getAttribute('aria-pressed');
  fire($('#b1'), 'click', true);
  fire($('#b1'), 'mouseleave');
  out.unpinned = lit() + $('#b1').getAttribute('aria-pressed');

  fire($('.translator__toggle'), 'click');
  out.toggle = $('.translator__toggle').textContent + ' ' + $('.translator__english').hidden;

  out.feedback = ['a', '1', 'z', 'b'].map(function (v) { return answer('#q1', v); });
  answer('#q2', 'a');
  out.firstQuizStillAnswered = !!$('#q1 input:checked');

  out.mermaidButtons = document.querySelectorAll('.mermaid button').length;
  out.refButtons = document.querySelectorAll('#refs button').length;
  out.nestedButtons = document.querySelectorAll('button button, .term-tooltip button').length;
}
window.addEventListener('load', function () {
  setTimeout(function () {
    try { run(); } catch (e) { out.error = String(e); }
    document.getElementById('out').textContent = JSON.stringify(out);
  }, 200);
});
'''


def find_chrome():
    candidates = [os.environ.get('CHROME')]
    candidates += [shutil.which(n) for n in ('google-chrome', 'chromium', 'chromium-browser')]
    candidates.append('/Applications/Google Chrome.app/Contents/MacOS/Google Chrome')
    return next((c for c in candidates if c and os.path.exists(c)), None)


CHROME = find_chrome()


def read_page(chrome, page, tmp, patience=60):
    """Open the page and return the results it wrote.

    Headless Chrome sometimes prints the page and then never exits, so this reads until the
    result is there and stops Chrome itself. Sometimes it hangs before printing: then retry
    once with a fresh profile. A second hang is a real failure.
    """
    for attempt in (1, 2):
        dump = pathlib.Path(tmp, f'dump{attempt}')
        with dump.open('wb') as out:
            run = subprocess.Popen(
                [chrome, '--headless', '--disable-gpu', '--no-first-run', '--dump-dom',
                 '--virtual-time-budget=3000', f'--user-data-dir={tmp}/profile{attempt}', page.as_uri()],
                stdout=out, stderr=subprocess.DEVNULL, start_new_session=True)
        deadline = time.monotonic() + patience
        try:
            while True:
                ended = run.poll() is not None  # before reading, so that no output is missed
                match = re.search(r'<pre id="out">(\{.*?\})</pre>',
                                  dump.read_text('utf-8', errors='replace'), re.S)
                if match:
                    return json.loads(match.group(1).replace('&amp;', '&'))
                if ended:
                    raise AssertionError('the page reported no results')
                if time.monotonic() > deadline:
                    break
                time.sleep(0.05)
        finally:
            try:
                os.killpg(run.pid, signal.SIGKILL)  # its own group: Chrome and its helpers only
            except OSError:
                pass  # already gone
            run.wait()
    raise AssertionError('Chrome hung twice without printing the page')


class ReadPageTest(unittest.TestCase):
    """With a stand-in for Chrome, so these run everywhere."""

    def read(self, script, patience):
        with tempfile.TemporaryDirectory() as tmp:
            chrome = pathlib.Path(tmp, 'chrome')
            chrome.write_text(f'#!/bin/sh\ncd "{tmp}"\n{script}\n')
            chrome.chmod(0o755)
            return read_page(str(chrome), pathlib.Path(tmp, 'page.html'), tmp, patience)

    def test_a_hang_after_printing_costs_nothing(self):
        start = time.monotonic()
        self.assertEqual(self.read("echo '<pre id=\"out\">{\"a\": 1}</pre>'; sleep 50", 40), {'a': 1})
        self.assertLess(time.monotonic() - start, 20)

    def test_one_hang_before_printing_is_retried(self):
        script = "[ -e seen ] || { touch seen; sleep 50; }; echo '<pre id=\"out\">{\"a\": 1}</pre>'"
        self.assertEqual(self.read(script, 2), {'a': 1})

    def test_two_hangs_and_an_empty_page_fail(self):
        with self.assertRaisesRegex(AssertionError, 'hung twice'):
            self.read('sleep 50', 1)
        with self.assertRaisesRegex(AssertionError, 'no results'):
            self.read('echo "<html></html>"', 30)


@unittest.skipUnless(CHROME, 'no Chrome found; set CHROME to test main.js')
class PageTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        tmp = tempfile.mkdtemp()
        # Chrome's helpers may still write to the profile for a moment.
        cls.addClassCleanup(shutil.rmtree, tmp, ignore_errors=True)
        page = pathlib.Path(tmp, 'page.html')
        page.write_text('<!DOCTYPE html><meta charset="UTF-8"><style>'
                        '.translator__code{overflow:hidden}</style>'
                        f'{BODY}<pre id="out"></pre><script>{MAIN_JS.read_text("utf-8")}</script>'
                        f'<script>{PROBE}</script>', encoding='utf-8')
        cls.out = read_page(CHROME, page, tmp)

    def check(self, **expected):
        self.assertNotIn('error', self.out)
        self.assertEqual({k: self.out[k] for k in expected}, expected)

    def test_first_bullet_is_marked_at_load(self):
        self.check(atLoad='b1')

    def test_hover_leaves_no_trail(self):
        self.check(hoverLines='3 b2', afterLeave='', hoverBullet='1 2 b1')

    def test_pin_survives_hovering(self):
        self.check(pinnedAfterLeave='1 2 b1', pinnedHoverOther='1 2 b1',
                   pressed='true false', unpinned='false')

    def test_toggle(self):
        self.check(toggle='Show true')

    def test_quiz_feedback_per_option(self):
        self.check(feedback=['about a', 'about 1', 'general', 'yes'])

    def test_quizzes_are_independent(self):
        self.check(firstQuizStillAnswered=True)

    def test_file_refs_leave_mermaid_and_controls_alone(self):
        self.check(mermaidButtons=0, refButtons=1, nestedButtons=0)


if __name__ == '__main__':
    unittest.main()
