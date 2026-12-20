# How to teach with a module

## Show it

- Closer to an infographic than a textbook: at least half of each screen is a diagram, code, cards or
  a quiz.
- At most 3 sentences in a row. When a fourth is needed, turn the idea into something visual:

| You are about to write | Use instead |
|---|---|
| a list of 3 or more parts | icon rows |
| a sequence of steps | step cards or a flowchart |
| "A talks to B" | a Mermaid sequence diagram |
| what some code does | the translator |

- One idea per screen. If there is more to say, add a screen (3-5 in total).

## Start from what the reader knows

- Open with something the reader has done or seen: "You press Save. Here is what happens next."
- Say why it matters before how it works: what can they now decide, debug, or ask for?
- Follow one real action from start to end instead of listing components.

## Use one good metaphor

Pick one that fits this concept, say it, then tie it to the code at once: "In this project, that is
...". Restaurants and kitchens are overused; look for something closer to the idea.

## Use real code

- Copy it exactly, so the reader can open the file and see the same lines. If a function is too long,
  choose a shorter passage (5-15 lines) rather than trimming it.
- Explain why a line is there, not only what it says: "include the key so the server knows who is
  asking", not "set the Authorization header".

## Explain every term

- Put a tooltip on each technical term the first time it appears, acronyms included. If a friend
  outside software wouldn't know the word, it needs one.
- One or two everyday sentences. Help the reader use the word: "A **flag** is an option you add to a
  command, like `--json`."

## Quiz understanding, not memory

- Ask about a new situation: "A user reports X. Where would you look first?" or "You want to add Y.
  What has to change?"
- Don't ask for definitions, file names, or syntax, or anything the reader can copy from above.
- A wrong answer gets a reason, not a verdict: say what makes it tempting and what to look at.
- One to three questions per module, after the screens that teach the answer.
