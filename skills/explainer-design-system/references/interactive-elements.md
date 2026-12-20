# Interactive elements

Copy these snippets into a `.screen__body` and replace the content. `test-compile-explain.sh` lints
every `html` block in this file, so each one is valid as written. `main.js` wires them up when the
page loads; a fragment never contains scripts or `on…=` handlers.

Replace `demo` at the start of ids with the module's slug.

## Diagram

First element in the screen body. Text about it comes after.

```html
<pre class="mermaid">
sequenceDiagram
  participant B as Browser
  participant S as Server
  B->>S: Save this note
  S-->>B: Saved
</pre>
<p>The browser asks, the server answers.</p>
```

Escape `<` as `&lt;` in labels. A plain `>` in arrows is fine.

## Translator (code and explanation)

```html
<p class="translator__tldr">This code keeps a visitor out until they log in.</p>
<div class="translator" data-translator>
  <div class="translator__panel translator__code">
    <div class="translator__panel-label">Code</div>
    <pre><code class="language-javascript">if (!session.user) {
  return redirect('/login');
}</code></pre>
  </div>
  <div class="translator__panel translator__english">
    <div class="translator__panel-label">In plain words</div>
    <ol>
      <li data-anchor="1-1">Is nobody logged in?</li>
      <li data-anchor="2-2">Then send the visitor to the login page and stop here.</li>
    </ol>
  </div>
  <button class="translator__toggle" type="button" data-show-label="Show explanation" data-hide-label="Hide explanation">Hide explanation</button>
</div>
<p class="translator__takeaway">The check runs before anything private is loaded.</p>
<p class="references">Source: <code>src/auth.js:12-14</code></p>
```

- `data-anchor` counts lines inside the snippet, starting at 1, not lines in the source file. Start
  the code right after `<code>`, without a line break.
- Hovering links the two sides; clicking a bullet pins it.
- All three texts around the code are required: the one above says what the code does, the one below
  says what it proves.

## Quiz

```html
<fieldset class="quiz-container" data-quiz data-correct="b"
          data-feedback-correct="Right: the check runs before the page is built."
          data-feedback-incorrect="Not quite. Look at what runs first."
          data-feedback-incorrect-a="The page is never built for this visitor, so it has nothing to hide.">
  <legend class="quiz-question">A visitor who isn't logged in opens the private page. What happens?</legend>
  <label class="quiz-option"><input type="radio" name="demo-quiz-1" value="a"><span>The page loads with its private parts hidden.</span></label>
  <label class="quiz-option"><input type="radio" name="demo-quiz-1" value="b"><span>The visitor lands on the login page.</span></label>
  <div class="quiz-feedback"></div>
</fieldset>
```

- `data-correct` is the `value` of the right option.
- Every option needs its own `value`, and all options of one quiz share one `name`.
- `data-feedback-incorrect` is the general hint. `data-feedback-incorrect-<value>` is optional and
  replaces it for that option; use it to say why that answer is tempting.
- One question per `fieldset`. The empty `quiz-feedback` is required; `main.js` fills it.

## Glossary tooltip

```html
<p>The visitor's <button class="term-trigger" type="button" aria-describedby="demo-tip-session">session</button><span role="tooltip" id="demo-tip-session" class="term-tooltip" hidden>The server's memory of who you are between two clicks.</span> decides what they see.</p>
```

## Step cards

```html
<div class="step-cards">
  <div class="step-card" data-step="1"><strong>Ask</strong><p>The browser requests a page.</p></div>
  <div class="step-card" data-step="2"><strong>Check</strong><p>The server looks up the session.</p></div>
  <div class="step-card" data-step="3"><strong>Answer</strong><p>It sends the page or the login form.</p></div>
</div>
```

## Icon rows

```html
<div class="icon-rows">
  <p><span class="icon-circle" style="background: var(--color-actor-1)">B</span> <strong>Browser</strong>: what the visitor sees</p>
  <p><span class="icon-circle" style="background: var(--color-actor-2)">S</span> <strong>Server</strong>: decides who may see it</p>
</div>
```

Give each part the same colour (`--color-actor-1` to `--color-actor-5`) through the whole module.

## Badge list

```html
<div class="badge-list">
  <span class="badge">--module</span>
  <span class="badge">--strict</span>
</div>
```

## Callout

```html
<p class="callout callout--insight">Checking early keeps private data out of every later step.</p>
```

`callout--note` gives background, `callout--warn` a trap, `callout--insight` the idea to remember. At
most two per screen.

## Code block

```html
<pre><code class="language-bash">bash scripts/check.sh --strict</code></pre>
```

Put a `language-*` class only on `<code>` inside `<pre>`, never on inline `<code>`.
