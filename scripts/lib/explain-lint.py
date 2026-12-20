#!/usr/bin/env python3
"""
explain-lint.py — guardrail for /explain fragments.

Usage:
  python3 explain-lint.py [--strict] [--no-lint] <fragment.html>...

Fragments are written by a model that reads a repository the user may not trust,
and the result opens in the user's browser. So rule 1 is a security rule: it
allows a fixed list of tags, attributes and URL schemes and fails on everything
else, instead of trying to list every dangerous form.

ERROR (always fails):
  1  active content: tags, attributes, URLs, styles or markup not on the lists below
  2  forbidden classes (the upstream chat widget, which the pipeline doesn't ship)
  3  quiz markup main.js can't run
 13  tags that don't pair up, which would break the modules after this one
WARN (fails with --strict):
  4  class not in styles.css             5  CSS variable not in styles.css
  6  aria-describedby without a target   7  language-* not in the allow-list
  8  diagram isn't first in its screen   9  screen without a visual element
 10  paragraph over 600 characters      11  unfilled __PLACEHOLDER__
 12  id used twice (checked across all the files given)

--no-lint skips rules 2-12. Rules 1 and 13 always run: the page would ship the
active content, or break.

Exit codes: 0 passed; 1 errors, or warnings with --strict.
"""

import html
import pathlib
import re
import secrets
import sys
from html.parser import HTMLParser

ALLOWED_TAGS = set('''
    a abbr b blockquote br button caption cite code col colgroup dd del details dfn
    div dl dt em fieldset figcaption figure h2 h3 h4 h5 h6 hr i input ins kbd label
    legend li mark ol p pre q s samp section small span strong sub summary sup table
    tbody td tfoot th thead tr u ul var wbr'''.split())
VOID_TAGS = {'br', 'col', 'hr', 'input', 'wbr'}
# HTML lets authors leave these open.
OPTIONAL_END_TAGS = {'colgroup', 'dd', 'dt', 'li', 'p', 'tbody', 'td', 'tfoot', 'th', 'thead', 'tr'}

# Event handlers (onclick, ...) fail because they aren't listed here.
# data-* names are listed one by one: Prism reads data-dependencies and data-src
# from the page and loads scripts and files from the values.
ALLOWED_ATTRS = set('''
    class id title lang dir role hidden style tabindex
    data-translator data-anchor data-show-label data-hide-label data-step
    data-quiz data-correct data-feedback-correct'''.split())
ALLOWED_ATTR_PREFIXES = ('aria-', 'data-feedback-incorrect')
TAG_ATTRS = {
    'a': {'href', 'target', 'rel'},
    'button': {'type'},
    'col': {'span'},
    'colgroup': {'span'},
    'details': {'open'},
    'input': {'type', 'name', 'value', 'checked'},
    'label': {'for'},
    'li': {'value'},
    'ol': {'start', 'reversed', 'type'},
    'td': {'colspan', 'rowspan', 'headers'},
    'th': {'colspan', 'rowspan', 'headers', 'scope'},
}
ALLOWED_INPUT_TYPES = {'radio', 'checkbox'}
ALLOWED_URL_SCHEMES = {'http', 'https', 'mailto'}
# CSS functions that load a file, and the escapes and comments that can hide names.
STYLE_LOADS_RE = re.compile(r'(?:url|src|image|image-set)\s*\(|\\|/\*|@import', re.I)
# Colours, text and layout inside the element. Not listed: whatever can place it over the
# rest of the page (position, z-index, transform, negative margins), for a fake dialog.
STYLE_PROPERTY_RE = re.compile(
    r'color|background(?:-color)?|border(?:-[a-z]+)*|font(?:-[a-z]+)*|opacity'
    r'|text-(?:align|decoration|transform|wrap)|line-height|letter-spacing|white-space|word-break'
    r'|overflow(?:-[a-z]+)*|(?:min-|max-)?(?:width|height)|(?:margin|padding)(?:-[a-z]+)*'
    r'|display|flex(?:-[a-z]+)*|grid-template-(?:columns|rows)|(?:row-|column-)?gap'
    r'|(?:align|justify)-[a-z]+|vertical-align|list-style(?:-type)?')
# Mermaid text can change its own settings (%%{...}%%, or a --- block on top) and load
# remote images (@{ img: ... }).
MERMAID_SETTINGS_RE = re.compile(r'%%\s*\{|^\s*---\s*$|\burl\s*\(|@import', re.I | re.M)
# HTML parsers disagree on where unusual comments and end tags stop, and a tag
# could hide in the difference. These plain forms end in the same place for all.
PLAIN_COMMENT_RE = re.compile(r'<!--[^<>]*-->')
PLAIN_END_TAG_RE = re.compile(r'</[A-Za-z][A-Za-z0-9]*[ \t\r\n]*>')

ALLOWED_LANGUAGES = {'bash', 'yaml', 'json', 'javascript', 'typescript',
                     'python', 'html', 'css', 'markdown'}
FORBIDDEN_CLASSES = {'chat-window', 'chat-message', 'chat-bubble', 'chat-typing',
                     'chat-progress', 'chat-next-btn', 'chat-all-btn', 'chat-reset-btn'}
VISUAL_CLASSES = {'mermaid', 'callout', 'step-cards', 'badge-list', 'icon-rows',
                  'quiz-container'}
MAX_PARAGRAPH = 600
# Random, so that a fragment can't contain it: the parser skips its checks for this one tag.
SENTINEL = f'explain-lint-end-{secrets.token_hex(8)}'


class Node:
    def __init__(self, tag, attrs=()):
        self.tag = tag
        self.attrs = {}
        for name, value in attrs:
            self.attrs.setdefault(name, value or '')  # browsers keep the first
        self.classes = self.attrs.get('class', '').split()
        self.children = []  # Node or str

    def walk(self):
        yield self
        for child in self.children:
            if isinstance(child, Node):
                yield from child.walk()

    def elements(self):
        return [c for c in self.children if isinstance(c, Node)]

    def text(self):
        return ''.join(c if isinstance(c, str) else c.text() for c in self.children)


class FragmentParser(HTMLParser):
    """Builds a small tree and records rule 1 errors."""

    def __init__(self):
        # With charrefs left alone, a '<' in text data is always a raw one.
        super().__init__(convert_charrefs=False)
        self.root = Node('#root')
        self.stack = [self.root]
        self.errors = []
        self.unpaired = []
        self.saw_end = False

    def error(self, message):  # also called by the base class on old Pythons
        self.errors.append(f'line {self.getpos()[0]}: {message}')

    def handle_starttag(self, tag, attrs):
        if tag == SENTINEL:
            self.saw_end = True
            return
        if tag not in ALLOWED_TAGS:
            self.error(f'<{tag}> is not an allowed tag')
        for name, value in attrs:
            self.check_attr(tag, name, value or '')
        node = Node(tag, attrs)
        node.line = self.getpos()[0]
        self.stack[-1].children.append(node)
        if tag not in VOID_TAGS:
            self.stack.append(node)

    def handle_startendtag(self, tag, attrs):
        # HTML ignores the slash in <div/>, so the element stays open.
        self.handle_starttag(tag, attrs)

    def handle_endtag(self, tag):
        depth = len(self.stack) - 1
        while self.stack[depth].tag != tag and self.stack[depth].tag in OPTIONAL_END_TAGS:
            depth -= 1
        if self.stack[depth].tag == tag:
            del self.stack[depth:]
            return
        inner = self.stack[-1]
        self.unpaired.append(f'line {self.getpos()[0]}: </{tag}> closes nothing' + (
            f'; <{inner.tag}> from line {inner.line} is still open' if inner is not self.root else ''))
        # Go on from the matching start tag, so that one mistake is one message.
        for i in range(len(self.stack) - 1, 0, -1):
            if self.stack[i].tag == tag:
                del self.stack[i:]
                return

    def handle_data(self, data):
        if re.search(r'<[A-Za-z/!?]', data):
            self.error('broken markup; write a literal < as &lt;')
        self.stack[-1].children.append(data)

    def handle_entityref(self, name):  # decoded, because Mermaid reads the decoded text
        self.stack[-1].children.append(html.unescape(f'&{name};'))

    def handle_charref(self, name):
        self.stack[-1].children.append(html.unescape(f'&#{name};'))

    def check_attr(self, tag, name, value):
        if (name not in ALLOWED_ATTRS and name not in TAG_ATTRS.get(tag, ())
                and not name.startswith(ALLOWED_ATTR_PREFIXES)):
            self.error(f'attribute {name}= is not allowed on <{tag}>')
            return
        if name == 'href':
            # Browsers drop whitespace and control characters inside a scheme.
            url = re.sub(r'[\x00-\x20\x7f-\xa0]', '', value)
            scheme = re.match(r'([^/?#:]*):', url)
            if scheme and scheme.group(1).lower() not in ALLOWED_URL_SCHEMES:
                self.error(f'URL scheme {scheme.group(1)[:30]}: is not allowed')
        elif name == 'style':
            self.check_style(value)
        elif tag == 'input' and name == 'type' and value.lower() not in ALLOWED_INPUT_TYPES:
            self.error(f'<input type="{value[:20]}"> is not allowed')

    def check_style(self, value):
        if STYLE_LOADS_RE.search(value):
            self.error('style= may not load files or use backslash escapes or comments')
            return
        for declaration in filter(str.strip, value.split(';')):
            prop, _, setting = declaration.partition(':')
            prop = prop.strip().lower()
            if not STYLE_PROPERTY_RE.fullmatch(prop):
                self.error(f'style property {prop[:30]} is not allowed')
            elif prop.startswith('margin') and re.search(
                    r'[-(]', re.sub(r'var\(\s*--[\w-]+\s*\)', '', setting)):
                self.error(f'style property {prop}: only positive values and var(--name) are allowed')


def blank(match):
    """Same length, so positions after the match stay right."""
    return ' ' * len(match.group())


def parse_fragment(content):
    """Return (tree, active-content errors, unpaired tags)."""
    parser = FragmentParser()
    # Checked on the raw text, so that a parser's reading can't hide a match.
    for plain, start, message in (
            (PLAIN_COMMENT_RE, r'<[!?]', 'only plain <!-- comments --> without < or > are allowed'),
            (PLAIN_END_TAG_RE, r'</', 'only plain end tags like </p> are allowed; '
                                      'write a literal < as &lt;')):
        for odd in re.finditer(start, plain.sub(blank, content)):
            line = content.count('\n', 0, odd.start()) + 1
            parser.errors.append(f'line {line}: {message}')
    if '\x00' in content:
        parser.error('NUL character')
    # An unclosed tag or quote would swallow the page after the fragment; here
    # it swallows this marker instead.
    parser.feed(f'{content}\n<{SENTINEL}>')
    parser.close()
    if not parser.saw_end:
        parser.error('unclosed tag, quote or raw-text element at the end of the file')
    for node in parser.root.walk():
        if 'mermaid' in node.classes:
            diagram = node.text()
            # The @{ } block is YAML, which has many ways to write the key img.
            if MERMAID_SETTINGS_RE.search(diagram) or (
                    '@{' in diagram and re.search(r'\bimg\b|\\', diagram, re.I)):
                parser.errors.append(f'line {node.line}: a diagram may not hold settings '
                                     '(%%{ }, a --- block), url( ) or an img: shape')
    parser.unpaired += [f'line {n.line}: <{n.tag}> is never closed'
                        for n in parser.stack[1:] if n.tag not in OPTIONAL_END_TAGS]
    return parser.root, parser.errors, parser.unpaired


def check_forbidden_classes(root):
    used = {c for n in root.walk() for c in n.classes}
    return [f'forbidden class .{c}' for c in sorted(used & FORBIDDEN_CLASSES)]


def check_quizzes(root):
    """main.js compares the chosen radio's value with data-correct."""
    problems = []
    for node in root.walk():
        if 'data-quiz' not in node.attrs:
            if 'quiz-container' in node.classes:
                problems.append('quiz: .quiz-container has no data-quiz attribute')
            continue
        radios = [n.attrs for n in node.walk()
                  if n.tag == 'input' and n.attrs.get('type', '').lower() == 'radio']
        values = [r.get('value', '') for r in radios]
        names = {r.get('name', '') for r in radios}
        if len(radios) < 2:
            problems.append('quiz: needs at least two <input type="radio"> options')
        elif '' in values or len(set(values)) != len(values):
            problems.append('quiz: every option needs its own non-empty value')
        elif '' in names or len(names) != 1:
            problems.append('quiz: all options need the same non-empty name')
        elif node.attrs.get('data-correct', '') not in values:
            problems.append('quiz: data-correct must equal one option value')
        if not any('quiz-feedback' in n.classes for n in node.walk()):
            problems.append('quiz: missing <div class="quiz-feedback"></div>')
    return problems


def check_classes(root, defined_classes):
    used = {c for n in root.walk() for c in n.classes if not c.startswith('language-')}
    return [f'class .{c} not in styles.css'
            for c in sorted(used - defined_classes - FORBIDDEN_CLASSES)]


def check_css_vars(root, defined_vars):
    used = {v for n in root.walk()
            for v in re.findall(r'var\(\s*(--[\w-]+)', n.attrs.get('style', ''))}
    return [f'undefined CSS var {v}' for v in sorted(used - defined_vars)]


def check_describedby(root):
    ids = {n.attrs['id'] for n in root.walk() if 'id' in n.attrs}
    wanted = {t for n in root.walk() for t in n.attrs.get('aria-describedby', '').split()}
    return [f'aria-describedby="{t}" has no matching id' for t in sorted(wanted - ids)]


def check_languages(root):
    used = {c[len('language-'):] for n in root.walk() for c in n.classes
            if c.startswith('language-')}
    return [f'language-{lang} not in allow-list' for lang in sorted(used - ALLOWED_LANGUAGES)]


def check_screens(root):
    problems = []
    screens = [n for n in root.walk() if 'screen' in n.classes]
    for number, screen in enumerate(screens, start=1):
        nodes = list(screen.walk())
        for body in (n for n in nodes if 'screen__body' in n.classes):
            first = body.elements()[:1]
            if (any('mermaid' in n.classes for n in body.walk())
                    and not (first and 'mermaid' in first[0].classes)):
                problems.append(f'diagram-first violation in screen {number}')
        if not any(n.tag in ('pre', 'table') or 'data-translator' in n.attrs
                   or VISUAL_CLASSES & set(n.classes) for n in nodes):
            problems.append(f'screen {number} has no visual element')
        for node in nodes:
            text = re.sub(r'\s+', ' ', node.text()).strip() if node.tag == 'p' else ''
            if len(text) > MAX_PARAGRAPH:
                problems.append(f'paragraph over {MAX_PARAGRAPH} characters in screen {number}')
    return problems


def check_placeholders(content):
    # Uppercase only, so __init__ in quoted code is fine.
    return [f'unfilled placeholder {t}'
            for t in sorted(set(re.findall(r'__[A-Z][A-Z0-9_]*__', content)))]


def check_duplicate_ids(root, seen, filename):
    """seen maps id -> file. Modules share one page, so ids must not repeat."""
    problems = []
    for node in root.walk():
        value = node.attrs.get('id')
        if value and value in seen:
            problems.append(f'id "{value}" is already used in {seen[value]}')
        elif value:
            seen[value] = filename
    return problems


def load_styles():
    css_path = pathlib.Path(__file__).resolve().parents[2] / 'templates/explain/styles.css'
    css = css_path.read_text(encoding='utf-8')
    return set(re.findall(r'\.([\w-]+)', css)), set(re.findall(r'(--[\w-]+)\s*:', css))


def main():
    args = sys.argv[1:]
    strict = '--strict' in args
    security_only = '--no-lint' in args
    paths = [a for a in args if a not in ('--strict', '--no-lint')]
    if not paths:
        print('explain-lint.py: no fragment files provided', file=sys.stderr)
        return 1

    defined_classes, defined_vars = load_styles()
    seen_ids = {}
    n_errors = n_warnings = 0
    for path in map(pathlib.Path, paths):
        try:
            content = path.read_text(encoding='utf-8')
        except (OSError, UnicodeDecodeError) as e:
            print(f'ERROR: cannot read {path}: {e}')
            n_errors += 1
            continue
        root, errors, unpaired = parse_fragment(content)
        # Active content usually leaves tags unpaired too; then only the cause is named.
        errors = [f'active content: {e}' for e in errors] or unpaired
        warnings = []
        if not security_only:
            errors += check_forbidden_classes(root) + check_quizzes(root)
            warnings = (check_classes(root, defined_classes)
                        + check_css_vars(root, defined_vars)
                        + check_describedby(root)
                        + check_languages(root)
                        + check_screens(root)
                        + check_placeholders(content)
                        + check_duplicate_ids(root, seen_ids, path.name))
        for message in errors:
            print(f'ERROR: {path.name}: {message}')
        for message in warnings:
            print(f'WARN: {path.name}: {message}')
        n_errors += len(errors)
        n_warnings += len(warnings)

    if security_only:
        print(f'lint: style rules skipped (--no-lint), {n_errors} errors')
    else:
        print(f'lint: {n_warnings} warnings, {n_errors} errors')
    return 1 if n_errors or (strict and n_warnings) else 0


if __name__ == '__main__':
    sys.exit(main())
