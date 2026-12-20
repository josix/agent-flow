#!/usr/bin/env bash

# Agent Flow - slug for an /explain module, read from stdin.
#
#   explain-slug.sh < topic          prints the slug for the topic
#   explain-slug.sh --check < slug   prints the slug if it is valid, else fails
#
# Stdin, because topics contain quotes, backticks and $() that a shell argument
# would expand.
#
# A topic whose characters all fit keeps its plain slug. When characters were
# dropped or the text was cut, different topics could share a slug and overwrite
# each other's module, so a checksum of the topic is added.

set -euo pipefail
export LC_ALL=C

MAX=40

INPUT="$(cat)"  # $(...) drops trailing newlines

if [[ "${1:-}" == "--check" ]]; then
  SLUG_RE='^[A-Za-z0-9][A-Za-z0-9_-]{0,79}$'
  if [[ ! "$INPUT" =~ $SLUG_RE ]]; then
    echo "Error: not a valid module slug (letters, digits, - and _)" >&2
    exit 1
  fi
  printf '%s\n' "$INPUT"
  exit 0
elif [[ $# -gt 0 ]]; then
  echo "Error: unknown option: $1 (the topic is read from stdin)" >&2
  exit 1
fi

TOPIC="$(printf '%s' "$INPUT" | tr '[:upper:]\n\t\r' '[:lower:]   ' | sed 's/^ *//; s/ *$//')"
if [[ -z "$TOPIC" ]]; then
  echo "Error: empty topic" >&2
  exit 1
fi

CHECKSUM="$(printf '%s' "$TOPIC" | cksum | cut -d' ' -f1)"
KEPT="$(printf '%s' "$TOPIC" | tr -cd 'a-z0-9 -')"
SLUG="$(printf '%s' "$KEPT" | tr ' ' '-' | sed 's/--*/-/g; s/^-//; s/-$//')"

if [[ -z "$SLUG" ]]; then
  # Nothing left, for example a topic written in Chinese.
  SLUG="topic-$CHECKSUM"
elif [[ "$KEPT" != "$TOPIC" || ${#SLUG} -gt $MAX ]]; then
  BASE="${SLUG:0:$((MAX - ${#CHECKSUM} - 1))}"
  SLUG="${BASE%-}-$CHECKSUM"
fi

printf '%s\n' "$SLUG"
