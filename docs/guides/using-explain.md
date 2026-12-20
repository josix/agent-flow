# Using Explain

`/agent-flow:explain` turns one topic of your codebase into an interactive HTML page with diagrams, code next to a plain explanation, glossary tooltips and a quiz.

```
/agent-flow:explain how does the login flow work
```

When it finishes, open the printed `file://` link to `explain-out/index.html`.

Write the topic in the language you want to read. The page uses that language, while code, names and paths stay as they are.

## What happens

1. **Scope.** Riko picks 3 to 8 code references and the terms a newcomer needs.
2. **Curriculum.** Senku plans 3 to 5 screens, one idea each.
3. **Authoring.** Speedwagon reads the referenced code and writes a brief and an HTML fragment.
4. **Assembly.** A script checks the fragment and builds the page. If the check fails, the old page stays as it was, and the command tells you that the new one isn't ready.

A `/deep-dive` beforehand is optional and gives Riko better context.

## Files

| File | Content |
|---|---|
| `explain-out/index.html` | The page, with every module you have created in this project |
| `explain-out/status.json` | State and revision notes per module |
| `.claude/explain-briefs/<slug>.md` | The brief of a module |
| `.claude/explain-briefs/<slug>.fragment.html` | The HTML of a module |

Git ignores all of them. The page needs no server, but it loads Prism and Mermaid from jsDelivr and a font from Google Fonts, so highlighting and diagrams need internet access. It quotes your source code: consider that before you share it.

Don't edit `index.html`. It is rebuilt on every run.

## Module names

The topic becomes the module's slug: `how does orchestration work` becomes `how-does-orchestration-work`. If characters are dropped or the text is cut, a checksum is added, so two topics can't overwrite each other's module. `c++ parser`, for example, gets a number at the end. The files in `.claude/explain-briefs/` show the slugs you have.

!!! note "Changed after 1.14"
    Up to 1.14, dropped characters and cut text left no trace in the slug. If you run such a topic again, it gets a new slug with a checksum and becomes a second module next to the old one. To keep only the new one, delete the old module's two files from `.claude/explain-briefs/` and run `/agent-flow:explain` again. `--revise <old slug>` still works. Plain topics of up to 40 characters, with only letters, digits, spaces and hyphens, keep their slug.

## Revise a module

```
/agent-flow:explain --revise how-does-orchestration-work
```

This keeps the scope and the curriculum and only rewrites the module. Put your wishes in the module's `notes` in `explain-out/status.json`; without notes you are asked. When the new page is built, the notes that were applied are cleared, so the next revision starts empty. `--revise` counts only at the beginning. To change what is taught, run the topic again with a more specific wording.

## What the check refuses

The page quotes code from a repository that you may not fully trust, and it opens in your browser. So the check allows a fixed list of HTML tags, attributes and link types, and everything else fails: scripts, event handlers such as `onclick`, frames, images, styles that load files or can cover the page, and diagrams that change Mermaid's settings. Tags must also be closed properly, because an open one would swallow the modules after it. Quoted code must be escaped.

A broken quiz and the chat-widget classes of the original design also fail. Other problems, such as an unknown class or a screen without a visual, are warnings.

Fragments written by version 1.14 or earlier may contain markup that is now refused. Because every fragment is checked on every build, one old module can block the page. Revise that module, or remove its two files from `.claude/explain-briefs/`.

## Troubleshooting

| Problem | What to do |
|---|---|
| `lint failed` | The message names the file and line. Revise that module |
| `cannot read explain-out/status.json` | The file holds your notes, so nothing was written. Repair the JSON, or move the file away |
| Diagrams or colours are missing | Check that the browser can reach `cdn.jsdelivr.net` |

## Credits

The teaching approach comes from [codebase-to-course](https://github.com/zarazhangrui/codebase-to-course) by Zara Zhang.

## Related documentation

- [Using Deep-Dive](using-deep-dive.md)
- [Agents Reference](../reference/agents.md#speedwagon): the authoring agent
