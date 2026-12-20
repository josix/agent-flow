"""
redact.py — masks credentials before the transcript loader (analyze.py) stores text.

This is a best effort: it knows common key formats and names such as PASSWORD or
token=. A secret without a known shape or name stays, so the database is private too.
"""
from __future__ import annotations

import re
from typing import Optional

MASK = "[REDACTED]"

# Formats that are recognisable by themselves.
TOKEN_RE = re.compile(r"""
    (?<![A-Za-z0-9])(?:
        (?:AKIA|ASIA)[0-9A-Z]{16}                                   # AWS access key ID
      | sk-[A-Za-z0-9_-]{20,}                                       # OpenAI and Anthropic, sk-proj- too
      | [srp]k_(?:live|test)_[A-Za-z0-9]{10,}                       # Stripe
      | gh[opusr]_[A-Za-z0-9]{20,} | github_pat_[A-Za-z0-9_]{20,}   # GitHub
      | glpat-[A-Za-z0-9_-]{20,}                                    # GitLab
      | xox[a-z]-[A-Za-z0-9-]{10,} | xapp-[A-Za-z0-9-]{10,}         # Slack
      | AIza[A-Za-z0-9_-]{30,}                                      # Google
      | npm_[A-Za-z0-9]{30,}
      | eyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]+     # JWT
    )""", re.X)

# The body too, up to the END line, a closing quote, or the end of the text when it was cut.
PEM_RE = re.compile(
    r"-----BEGIN [A-Z0-9 ]*PRIVATE KEY(?: BLOCK)?-----.*?"
    r"(?:-----END [A-Z0-9 ]*PRIVATE KEY(?: BLOCK)?-----|(?=\\{0,8}[\"'])|\Z)", re.S)

URL_PASSWORD_RE = re.compile(r"(://[^\s/:@\"']*:)[^\s/@\"']+(?=@)")
AUTH_HEADER_RE = re.compile(r"\b((?:bearer|basic)\s+)[A-Za-z0-9._~+/=-]{8,}", re.I)

# NAME=value, "name": "value", --name value. Text may sit in JSON, where quotes are written \",
# and must stay valid JSON. So after a quoted name only a quoted value is masked: a bare one
# there is a number, true, false or null. "tokens" is left out: those are counts.
# The lengths are limited because a transcript line can be megabytes, and an open-ended
# scan from every start would take minutes.
_NAME = (r"(?:password|passwd|passphrase|secret|token(?!s)|api[_-]?key|access[_-]?key"
         r"|private[_-]?key|credential)[\w-]{0,40}")
_QUOTED = r"(\\{0,8}[\"'])(?:(?!\2)(?:\\{3}[\"']|\\.|.)){1,2000}?(?=\2)"  # an escaped quote doesn't end it
QUOTED_VALUE_RE = re.compile(rf"({_NAME}(?:\\{{0,8}}[\"'])?\s{{0,9}}(?:=>|[:=])\s{{0,9}}|(?<!-)--[\w-]{{0,40}}{_NAME}\s{{1,9}}){_QUOTED}", re.I | re.S)
BARE_VALUE_RE = re.compile(rf"({_NAME}\s{{0,9}}(?:=>|[:=])[ \t]{{0,9}}|(?<!-)--[\w-]{{0,40}}{_NAME}[ \t]{{1,9}})[^\s\"'\\,;&|(){{}}\[\]]+", re.I)


def redact(s: Optional[str]) -> Optional[str]:
    if s is None:
        return None
    s = PEM_RE.sub(MASK, s)
    s = TOKEN_RE.sub(MASK, s)
    s = URL_PASSWORD_RE.sub(rf"\1{MASK}", s)
    s = AUTH_HEADER_RE.sub(rf"\1{MASK}", s)
    s = QUOTED_VALUE_RE.sub(rf"\1\2{MASK}", s)
    return BARE_VALUE_RE.sub(rf"\1{MASK}", s)
