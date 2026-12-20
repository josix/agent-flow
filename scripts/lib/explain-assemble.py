#!/usr/bin/env python3
"""
explain-assemble.py — build explain-out/index.html and status.json.

Usage (run by compile-explain.sh, from the project root, after the lint):
  python3 explain-assemble.py <briefs_dir> <templates_dir> <out_dir> <page_slug> <revise_slug>

page_slug names the module whose brief gives the page its title and language;
revise_slug is the module to reset to "pending". Either may be empty.
"""

import datetime
import html
import json
import os
import pathlib
import re
import sys
import tempfile

FRAGMENT_SUFFIX = '.fragment.html'
LANG_RE = re.compile(r'[A-Za-z]{2,3}(-[A-Za-z0-9]{2,8})*')
SLOT_RE = re.compile(r'/\* __(STYLES|SCRIPT)__ \*/|<!-- __(MODULE_FRAGMENT)__ -->'
                     r'|__(TITLE|DATE|SLUG|LANG)__')
EMPTY_COURSE = ('<p>No modules found. Run <code>/agent-flow:explain &lt;topic&gt;'
                '</code> first.</p>')


def read_status(path):
    """status.json holds the user's revision notes, so a file we can't read is
    an error, never a reason to start over."""
    if not path.exists():
        return {}
    try:
        status = json.loads(path.read_text(encoding='utf-8'))
        modules = status['modules']
        return {m['slug']: m for m in modules}
    except (OSError, ValueError, KeyError, TypeError) as e:
        sys.exit(f'Error: cannot read {path} ({type(e).__name__}: {e}).\n'
                 'It holds your revision notes, so nothing was written. '
                 'Fix the JSON, or move the file away to start fresh.')


def read_frontmatter(path):
    if not path.exists():
        return {}
    match = re.match(r'---\s*\n(.*?)\n---\s*(?:\n|$)', path.read_text(encoding='utf-8'), re.S)
    fields = {}
    for line in match.group(1).splitlines() if match else []:
        key, sep, value = line.partition(':')
        value = value.strip()
        if len(value) > 1 and value[0] == value[-1] and value[0] in '"\'':
            value = value[1:-1]
        if sep:
            fields[key.strip()] = value
    return fields


def fill_template(template, values):
    """Fill every slot in one pass, so text inside a fragment or a title that
    looks like a slot stays as it is."""
    missing = set(values)

    def fill(match):
        name = match.group(1) or match.group(2) or match.group(3)
        missing.discard(name)
        return values[name]

    page = SLOT_RE.sub(fill, template)
    if missing:
        sys.exit(f'Error: _base.html has no slot for {", ".join(sorted(missing))}.')
    return page


def write_atomic(path, text):
    # mkstemp: a name that can be guessed could already be a link to another file.
    handle, tmp = tempfile.mkstemp(prefix=f'{path.name}.tmp.', dir=path.parent)
    try:
        with open(handle, 'w', encoding='utf-8') as out:
            out.write(text)
        umask = os.umask(0)
        os.umask(umask)
        os.chmod(tmp, 0o666 & ~umask)  # mkstemp makes it private; use the normal mode
        os.replace(tmp, path)
    except BaseException:
        os.unlink(tmp)
        raise


def main():
    briefs_dir, templates_dir, out_dir = map(pathlib.Path, sys.argv[1:4])
    page_slug, revise_slug = sys.argv[4:6]
    status_path = out_dir / 'status.json'

    previous = read_status(status_path)
    fragments = {p.name[:-len(FRAGMENT_SUFFIX)]: p.read_text(encoding='utf-8')
                 for p in sorted(briefs_dir.glob('*' + FRAGMENT_SUFFIX))}
    brief = read_frontmatter(briefs_dir / f'{page_slug}.md') if page_slug else {}
    lang = brief.get('lang', '')

    def template_file(name):
        return (templates_dir / name).read_text(encoding='utf-8')

    page = fill_template(template_file('_base.html'), {
        'STYLES': template_file('styles.css'),
        'SCRIPT': template_file('main.js'),
        'MODULE_FRAGMENT': '\n'.join(fragments.values()) or EMPTY_COURSE,
        'TITLE': html.escape(brief.get('title') or page_slug or 'Explain'),
        'DATE': datetime.date.today().isoformat(),
        'SLUG': html.escape(page_slug or 'explain'),
        'LANG': lang if LANG_RE.fullmatch(lang) else 'en',
    })

    modules = []
    for slug in fragments:
        module = dict(previous.get(slug) or {'slug': slug, 'state': 'pending', 'notes': ''})
        if slug == revise_slug:
            module['state'] = 'pending'
        modules.append(module)
    generated = datetime.datetime.now(datetime.timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')

    write_atomic(out_dir / 'index.html', page)
    write_atomic(status_path, json.dumps({'generated': generated, 'modules': modules},
                                         indent=2, ensure_ascii=False) + '\n')


if __name__ == '__main__':
    main()
