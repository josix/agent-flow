#!/usr/bin/env python3
"""Tests for explain-lint.py: one failing fixture per rule, active-content
bypass attempts, and the snippets the design skill tells authors to copy.
Run by scripts/validate-plugin.sh."""

import pathlib
import re
import subprocess
import sys
import tempfile
import unittest

LIB = pathlib.Path(__file__).resolve().parent
ROOT = LIB.parents[1]
LINT = LIB / 'explain-lint.py'
REFERENCE = ROOT / 'skills/explainer-design-system/references/interactive-elements.md'


def lint(*contents, flags=()):
    """Lint the given fragments; return (exit code, ERROR lines, WARN lines)."""
    with tempfile.TemporaryDirectory() as tmp:
        paths = []
        for i, content in enumerate(contents):
            path = pathlib.Path(tmp, f'f{i}.fragment.html')
            path.write_bytes(content if isinstance(content, bytes) else content.encode('utf-8'))
            paths.append(str(path))
        run = subprocess.run([sys.executable, str(LINT), *flags, *paths],
                             stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    lines = run.stdout.decode('utf-8').splitlines()
    return (run.returncode, [x for x in lines if x.startswith('ERROR')],
            [x for x in lines if x.startswith('WARN')])


def screen(body):
    """A valid module around body; the callout satisfies the visual rule."""
    return ('<section class="module"><section class="screen"><h3 class="screen__title">S</h3>'
            f'<div class="screen__body">{body}<p class="callout">c</p></div></section></section>')


def quiz(attrs='data-quiz data-correct="b"', first='name="q" value="a"',
         second='name="q" value="b"', feedback='<div class="quiz-feedback"></div>'):
    return (f'<fieldset class="quiz-container" {attrs}>'
            f'<label class="quiz-option"><input type="radio" {first}>A</label>'
            f'<label class="quiz-option"><input type="radio" {second}>B</label>{feedback}</fieldset>')


# Every entry must be refused as active content. Comments name the trick.
ACTIVE_CONTENT = {
    'the linter\'s own marker name': '<explain-lint-end autofocus tabindex="0" onfocus="x()">',
    'script': '<script>alert(1)</script>',
    'script, letter case': '<ScRiPt src=//x></sCrIpT>',
    'script, slash': '<script/x>alert(1)</script>',
    'iframe': '<iframe srcdoc="x"></iframe>',
    'frame': '<frameset><frame src=x></frameset>',
    'object': '<object data=x></object>',
    'embed': '<embed src=x>',
    'base': '<base href="https://evil.example/">',
    'meta refresh': '<meta http-equiv=refresh content="0;url=x">',
    'link': '<link rel=stylesheet href=x>',
    'style': '<style>@import "x"</style>',
    'form': '<form action=x></form>',
    'svg': '<svg/onload=alert(1)>',
    'math': '<math><a href=x>y</a></math>',
    'template': '<template><p>x</p></template>',
    'img': '<img src=x>',
    'onclick, double quotes': '<p onclick="a()">x</p>',
    'onclick, single quotes': "<p onclick='a()'>x</p>",
    'onclick, no quotes': '<p onclick=a()>x</p>',
    'onclick, letter case and spaces': '<p ONCLICK = "a()">x</p>',
    'onclick, newline': '<p\nonclick\n=\n"a()">x</p>',
    'onclick, after a slash': '<p/onclick=a()>x</p>',
    'onclick, after a closed quote': '<p title="t"onclick=a()>x</p>',
    'onclick, after a fake comment in an attribute':
        '<p title="<!--" onclick="a()" class="-->">x</p>',
    'other event': '<details open ontoggle=a()>x</details>',
    'javascript url': '<a href="javascript:a()">x</a>',
    'javascript url, single quotes and case': "<a HREF='JaVaScRiPt:a()'>x</a>",
    'javascript url, entity': '<a href="java&#115;cript&colon;a()">x</a>',
    'javascript url, tab': '<a href="java\tscript:a()">x</a>',
    'javascript url, leading control character': '<a href="&#1; javascript:a()">x</a>',
    'javascript url, second href': '<a href="#x" href="javascript:a()">x</a>',
    'data url': '<a href="data:text/html,x">x</a>',
    'vbscript url': '<a href="vbscript:x">x</a>',
    'formaction': '<button formaction="javascript:a()">x</button>',
    'image input': '<input type=image src=x>',
    'prism loads scripts from data-dependencies': '<pre data-dependencies="../x"></pre>',
    'prism fetches data-src': '<pre data-src="https://x"></pre>',
    'style loads a file': '<p style="background:url(https://x)">x</p>',
    'style, escaped name': r'<p style="background:u\72l(https://x)">x</p>',
    'style covers the page': '<div style="position:fixed">x</div>',
    'style covers the page, case and order': '<div style="color:red; Z-Index : 9">x</div>',
    'style covers the page, comment': '<div style="/**/position:fixed">x</div>',
    'style covers the page, transform': '<div style="transform:scale(99)">x</div>',
    'style covers the page, inset': '<div style="inset:0">x</div>',
    'style covers the page, negative margin': '<div style="margin:0 0 -999px">x</div>',
    'style covers the page, calculated margin': '<div style="margin-top:calc(0px - 999px)">x</div>',
    'style covers the page, margin fallback': '<div style="margin-top:var(--x, -9px)">x</div>',
    'diagram settings': '<pre class="mermaid">%%{init: {"theme": "dark"}}%%\ngraph TD</pre>',
    'diagram settings, entities': '<pre class="mermaid">%%&#x7b;init: {}}%%\ngraph TD</pre>',
    'diagram settings, split by a tag': '<pre class="mermaid">%%<b></b>{init: {}}%%\ngraph TD</pre>',
    'diagram settings, front matter': '<pre class="mermaid">\n---\nconfig:\n  theme: dark\n---\ngraph TD</pre>',
    'diagram settings, second class attribute':
        '<pre class="mermaid" class="x">%%{init: {"theme": "dark"}}%%\ngraph TD</pre>',
    'diagram loads an image': '<pre class="mermaid">graph TD; A@{ img: "https://x" }</pre>',
    'diagram loads an image, quoted key': '<pre class="mermaid">graph TD; A@{ "img" : "https://x" }</pre>',
    'diagram loads an image, escaped key': r'<pre class="mermaid">graph TD; A@{ "\x69mg": "https://x" }</pre>',
    'diagram loads an image, entity': '<pre class="mermaid">graph TD; A@{ img&colon; "https://x" }</pre>',
    'diagram style loads a file': '<pre class="mermaid">graph TD; style A fill:url(https://x)</pre>',
    'comment closed early': '<!--><script>a()</script>-->',
    'comment closed early, dash': '<!---><script>a()</script>-->',
    'comment closed by --!>': '<!-- --!><script>a()</script><!-- -->',
    'comment, space before >': '<!-- a -- > <p title="--><img src=x onerror=a()>"></p>',
    'quote in an end tag': '</p x="><p title="><img src=x onerror=a()>">',
    'unclosed quote in an end tag': '</p x="',
    'cdata': '<![CDATA[><img src=x onerror=a()>]]>',
    'processing instruction': '<?x ><img src=x onerror=a()>?>',
    'unclosed tag at the end': '<img src=x onerror=a() ',
    'unclosed quote at the end': '<p title="',
    'unclosed comment at the end': '<!-- x',
    'NUL': '<p>\x00</p>',
}

# rule -> (kind, expected message, fragments)
RULES = {
    'forbidden class': ('ERROR', 'forbidden class .chat-window',
                        [screen("<div class='chat-window'>c</div>")]),
    'quiz: no data-quiz': ('ERROR', 'has no data-quiz', [screen(quiz(attrs=''))]),
    'quiz: one option': ('ERROR', 'at least two',
                         [screen('<div data-quiz data-correct="a"><input type="radio" name="q" '
                                 'value="a"><div class="quiz-feedback"></div></div>')]),
    'quiz: same values': ('ERROR', 'own non-empty value', [screen(quiz(first='name="q" value="b"'))]),
    'quiz: two names': ('ERROR', 'same non-empty name', [screen(quiz(first='name="p" value="a"'))]),
    'quiz: wrong key': ('ERROR', 'data-correct must equal',
                        [screen(quiz(attrs='data-quiz data-correct="B"'))]),
    'quiz: no feedback': ('ERROR', 'missing <div class="quiz-feedback">', [screen(quiz(feedback=''))]),
    'undefined class': ('WARN', 'class .nope not in styles.css', [screen("<p class='nope'>x</p>")]),
    'undefined CSS variable': ('WARN', 'undefined CSS var --nope',
                               [screen("<p style='color: var(--nope, red)'>x</p>")]),
    'aria-describedby': ('WARN', 'aria-describedby="gone" has no matching id',
                         [screen("<button type='button' aria-describedby='gone'>x</button>")]),
    'language': ('WARN', 'language-cobol not in allow-list',
                 [screen("<pre><code class='language-cobol'>x</code></pre>")]),
    'diagram first': ('WARN', 'diagram-first violation in screen 1',
                      [screen("<p>intro</p><pre class='mermaid'>graph TD</pre>")]),
    'no visual': ('WARN', 'screen 1 has no visual element',
                  ['<section class="screen module"><p>only text</p></section>']),
    'long paragraph': ('WARN', 'paragraph over 600 characters', [screen(f'<p>{"字" * 601}</p>')]),
    'placeholder': ('WARN', 'unfilled placeholder __MODULE_TLDR__', [screen('<p>__MODULE_TLDR__</p>')]),
    'duplicate id': ('WARN', 'id "tip" is already used in f0',
                     [screen('<p id="tip">x</p>'), screen('<p id="tip">y</p>')]),
}


# Tags that don't pair up -> the message.
UNPAIRED = {
    '<div>x': '<div> is never closed',
    'x</div>': '</div> closes nothing',
    '<div><strong>x</div>': '</div> closes nothing; <strong>',
    '<p>x</p></p>': '</p> closes nothing',
    'x</main>': '</main> closes nothing',
    'x</body>': '</body> closes nothing',
    'x</br>': '</br> closes nothing',
}


class LintTest(unittest.TestCase):
    def test_unpaired_tags_fail_even_without_the_style_rules(self):
        for markup, message in UNPAIRED.items():
            for flags in ([], ['--no-lint']):
                with self.subTest(markup, flags=flags):
                    code, errors, _ = lint(markup, flags=flags)
                    self.assertEqual((code, len(errors)), (1, 1), errors)
                    self.assertIn(message, errors[0])

    def test_optional_end_tags_and_harmless_styles_pass(self):
        body = ('<ul><li>a<li>b</ul><dl><dt>a<dd>b</dl>'
                '<table><tr><th>a<td>b<tr><td>c</table><div><p>a</div>'
                '<p style="color: var(--color-ink, #111); background:#fff;margin: 0 var(--space-4) 1em;'
                ' text-align:center">x</p>'
                '<p>%%{ and position: fixed and img: as text</p>')
        self.assertEqual(lint(screen(body), flags=['--no-lint']), (0, [], []))
        self.assertEqual(lint('<pre class="mermaid">graph TD; A@{ shape: cyl } --- B["a &amp; b"]</pre>',
                              flags=['--no-lint']), (0, [], []))

    def test_active_content_is_refused(self):
        for name, markup in ACTIVE_CONTENT.items():
            with self.subTest(name):
                # Last in the file, so the unclosed cases really are unclosed.
                code, errors, _ = lint(screen('<p>ok</p>') + '\n' + markup)
                self.assertEqual(code, 1)
                self.assertTrue(errors and all('active content' in e for e in errors), errors)

    def test_no_lint_still_refuses_active_content(self):
        self.assertEqual(lint(screen('<script>a()</script>'), flags=['--no-lint'])[0], 1)
        self.assertEqual(lint(screen('<p class="chat-window">x</p>'), flags=['--no-lint'])[0], 0)

    def test_each_rule_fires_alone(self):
        for name, (kind, message, fragments) in RULES.items():
            with self.subTest(name):
                code, errors, warnings = lint(*fragments)
                hits, others = (errors, warnings) if kind == 'ERROR' else (warnings, errors)
                self.assertEqual(len(hits), 1, hits)
                self.assertIn(message, hits[0])
                self.assertEqual(others, [])
                self.assertEqual(code, 1 if kind == 'ERROR' else 0)
                self.assertEqual(lint(*fragments, flags=['--strict'])[0], 1)

    def test_unreadable_file_fails(self):
        self.assertEqual(lint(b'<p>\xff</p>')[0], 1)
        missing = subprocess.run([sys.executable, str(LINT), '/nonexistent.html'],
                                 stdout=subprocess.DEVNULL)
        self.assertEqual(missing.returncode, 1)

    def test_escaped_code_and_normal_links_pass(self):
        body = ('<pre><code>&lt;script&gt;alert(1)&lt;/script&gt; a < b && c <= d</code></pre>'
                '<!-- src/a.js:1-2 -->'
                '<p>the onclick= attribute, javascript: and url(x) as text</p>'
                '<p title="a > b"><a href="https://example.com/a:b">x</a> <a href="#s">y</a> '
                '<a href="docs/a:b">z</a><br/></p>')
        self.assertEqual(lint(screen(body), flags=['--strict']), (0, [], []))

    def test_documented_snippets_pass(self):
        snippets = re.findall(r'^```html\n(.*?)^```', REFERENCE.read_text(encoding='utf-8'),
                              re.S | re.M)
        self.assertGreaterEqual(len(snippets), 9)
        for snippet in snippets:
            with self.subTest(snippet[:60]):
                self.assertEqual(lint(screen(snippet), flags=['--strict']), (0, [], []))


if __name__ == '__main__':
    unittest.main()
