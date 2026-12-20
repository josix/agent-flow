---
name: explainer-design-system
user-invocable: false
description: Markup rules and teaching style for the HTML fragments that Speedwagon writes in the agent-flow /explain pipeline. Use only when authoring or revising a .claude/explain-briefs/*.fragment.html file; to create an explainer, run /agent-flow:explain instead.
metadata:
  source: "https://github.com/zarazhangrui/codebase-to-course"
  upstream_author: "Zara Zhang (https://github.com/zarazhangrui)"
---

# Explainer Design System

How to write one `/explain` module: a `<section class="module">` fragment that the assembler puts
into `explain-out/index.html`. The page shell, `styles.css` and `main.js` belong to the pipeline
(`templates/explain/`); a fragment brings only HTML that uses them.

## Build with these

| Element | Classes | Use it for |
|---|---|---|
| Diagram | `<pre class="mermaid">` | Parts that talk to each other, flows, states |
| Translator | `translator`, `translator__*`, with `data-translator` | Real code next to a plain explanation; one per module |
| Quiz | `quiz-container` with `data-quiz` | Letting the reader apply the idea |
| Glossary tooltip | `term-trigger` + `term-tooltip` | Every technical term, on first use |
| Step cards | `step-cards` > `step-card` with `data-step` | A sequence |
| Icon rows | `icon-rows`, `icon-circle` | The parts and what each one does |
| Badge list | `badge-list` > `badge` | Short sets of names or flags |
| Callout | `callout` + `callout--note`, `--warn` or `--insight` | One point to remember |
| Code block | `<pre><code class="language-…">` | Code that needs no line-by-line explanation |

Copy the markup from `references/interactive-elements.md`. It is tested against the lint; markup from
memory, or from the upstream project, often isn't valid here. Page structure comes from
`module-fragment.html.tmpl`. Read `references/content-philosophy.md` for how to teach with it.

## Rules the assembler checks

Errors stop the build:

- **Active content.** Only plain content tags, the attributes shown in the reference, and `http`,
  `https`, `mailto`, relative or `#` links are allowed. No `<script>`, `<style>`, `<iframe>`, `<img>`,
  `<svg>`, or `on…=` handlers. `style` takes only colours, text and layout: no `url()`, `position`, `z-index`,
  `transform` or negative margins. A diagram may not contain `%%{…}%%`, a `---` settings block or images.
  The fragment quotes code from a repository the
  reader may not trust, so anything that could run or load something is refused. Escape quoted code:
  `&lt;script&gt;` is fine, `<script>` is not.
- **Chat widget classes** (`chat-window`, `chat-message`, ...). Not shipped here; use a diagram.
- **Broken quizzes.** See the quiz rules in the reference.
- **Tags that don't pair up.** An open tag would swallow the modules after yours.

Warnings are defects to fix, though the page still builds:

- a class or CSS variable that isn't in `styles.css`, or a `language-*` other than bash, yaml, json,
  javascript, typescript, python, html, css, markdown
- an `aria-describedby` without its `id`, or an `id` used twice (modules share the page, so start every
  `id` with the slug)
- a Mermaid diagram that isn't the first element of its `.screen__body`: the diagram carries the idea
  and the text comments on it
- a screen with only text, a paragraph over 600 characters, a leftover `__PLACEHOLDER__`

## Credits

Adapted from [codebase-to-course](https://github.com/zarazhangrui/codebase-to-course) by Zara Zhang.
The teaching approach and the element types are hers; the markup is agent-flow's own.
