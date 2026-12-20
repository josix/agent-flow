---
slug: how-saving-a-note-works
title: How saving a note works
authored-by: Speedwagon
lang: en
---

<!-- Example of the shape. The project and its files are made up; every reference in a real brief
     must come from the source files. -->

## tldr

When you press Save, the note is written to a queue first and to the database a moment later, so the
button feels instant even when the database is slow.

## metaphor

A coat check: you hand over the coat, get a ticket at once, and someone hangs it up after you leave.

## teaching_arc

4 screens, from pressing Save to what happens when the database is down.

- **Screen 1 — You press Save**: what the reader sees, and why it is instant. [sequence diagram]
- **Screen 2 — Who does what**: browser, API, queue, worker. [icon rows]
- **Screen 3 — The ticket**: the code that answers before the work is done. [translator]
- **Screen 4 — When the database is down**: the note waits in the queue. [quiz]

## code_refs

- src/api/notes.js:21-30 — puts the note on the queue and answers (used in the translator)
- src/worker.js:8-19 — takes notes from the queue and writes them
- src/queue.js:40-52 — retries after a failure

## quiz

- Question: The database is down for a minute. A user presses Save. What do they see?
- Correct: "Saved", as usual; the note is written once the database is back.
- Distractor: an error message. Tempting, because the write does fail at first.

## glossary

- **queue**: a waiting line for work that can happen a little later
- **worker**: a program that takes jobs from the queue, one by one
- **retry**: trying the same job again after it failed
