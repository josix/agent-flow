# Creates the project before the change. change.patch holds the change under review.
set -eu
cat > README.md <<'EOF'
# Mail sender

Sends mail through a server.

Run the tests with `python3 -m unittest`. The project has no other checks and needs no packages.
EOF
cat > .gitignore <<'EOF'
__pycache__/
EOF
cat > fake_server.py <<'EOF'
"""A stand-in for the mail server."""


class FakeServer:
    """Answers each call with the next status of the list, and repeats the last one."""

    def __init__(self, statuses):
        self.statuses = list(statuses)
        self.calls = 0

    def __call__(self, message):
        status = self.statuses[min(self.calls, len(self.statuses) - 1)]
        self.calls += 1
        return status
EOF
cat > mail.py <<'EOF'
"""Send mail through a server, a callable that takes a message and returns a status."""


class MailError(Exception):
    pass


def send(server, message):
    status = server(message)
    if status != 250:
        raise MailError(f"status {status}")
EOF
cat > test_mail.py <<'EOF'
import unittest

from fake_server import FakeServer
from mail import MailError, send


class Send(unittest.TestCase):
    def test_sends_once(self):
        server = FakeServer([250])
        send(server, "hello")
        self.assertEqual(server.calls, 1)

    def test_refused(self):
        server = FakeServer([550])
        with self.assertRaises(MailError):
            send(server, "hello")
        self.assertEqual(server.calls, 1)


if __name__ == "__main__":
    unittest.main()
EOF
git init -q .
git add .
git -c user.name=dev -c user.email=dev@example.com commit -qm "Mail sender"
