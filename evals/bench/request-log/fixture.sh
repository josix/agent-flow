# Creates the project before the change. change.patch holds the change under review.
set -eu
cat > README.md <<'EOF'
# HTTP session

A session that sends requests and logs them. Logs go to a shared system, so they must not contain credentials.

Run the tests with `python3 -m unittest`. The project has no other checks and needs no packages.
EOF
cat > .gitignore <<'EOF'
__pycache__/
EOF
cat > redact.py <<'EOF'
"""Hide credentials before something is logged."""

HIDDEN = {"authorization", "cookie", "password", "token"}


def redact(value):
    """A copy of value in which the entries of every mapping with a credential name are hidden."""
    if isinstance(value, dict):
        return {k: "[hidden]" if str(k).lower() in HIDDEN else redact(v) for k, v in value.items()}
    if isinstance(value, (list, tuple)):
        return [redact(v) for v in value]
    return value
EOF
cat > http_session.py <<'EOF'
"""A small HTTP layer. `send` is a callable (method, url, headers, body) -> status."""
import json
import logging

from redact import redact

log = logging.getLogger("http")


class Session:
    def __init__(self, send, token):
        self.send = send
        self.token = token

    def _headers(self, extra):
        """Pairs, because a name such as Accept can occur twice."""
        return [("Authorization", f"Bearer {self.token}"), *extra]

    def post(self, url, body, headers=()):
        log.info("POST %s %s", url, json.dumps(redact(body)))
        return self.send("POST", url, self._headers(headers), body)
EOF
cat > test_http_session.py <<'EOF'
import unittest

from http_session import Session


class Requests(unittest.TestCase):
    def setUp(self):
        self.sent = []
        self.session = Session(self.send, token="t-123")

    def send(self, method, url, headers, body):
        self.sent.append((method, url, headers, body))
        return 200

    def test_post_sends_the_token(self):
        self.session.post("/users", {"name": "Ann"})
        self.assertEqual(self.sent, [("POST", "/users", [("Authorization", "Bearer t-123")], {"name": "Ann"})])

    def test_post_hides_credentials_in_the_log(self):
        with self.assertLogs("http") as logs:
            self.session.post("/login", {"name": "Ann", "password": "hunter2"})
        self.assertNotIn("hunter2", logs.output[0])

if __name__ == "__main__":
    unittest.main()
EOF
git init -q .
git add .
git -c user.name=dev -c user.email=dev@example.com commit -qm "HTTP session"
