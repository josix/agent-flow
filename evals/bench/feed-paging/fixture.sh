# Creates the project before the change. change.patch holds the change under review.
set -eu
cat > README.md <<'EOF'
# Event feed client

Reads events from a paged feed.

Run the tests with `python3 -m unittest`. The project has no other checks and needs no packages.
EOF
cat > .gitignore <<'EOF'
__pycache__/
EOF
cat > client.py <<'EOF'
"""Client for the event feed."""


class FeedClient:
    """Reads pages of events from a transport, a callable that takes a cursor and a size."""

    def __init__(self, transport, page_size=100):
        self.transport = transport
        self.page_size = page_size

    def get_page(self, cursor=None):
        """Return (events, next_cursor).

        The server drops events that the caller may not see after it cut the page, so a page
        can hold fewer than page_size events, or none. Only next_cursor None marks the end.
        """
        reply = self.transport(cursor, self.page_size)
        return reply["events"], reply.get("next")
EOF
cat > test_client.py <<'EOF'
import unittest

from client import FeedClient


def server(pages):
    """A transport that serves the given pages in order; the cursor is the page number."""
    def transport(cursor, size):
        number = cursor or 0
        following = number + 1 if number + 1 < len(pages) else None
        return {"events": pages[number], "next": following}
    return transport


def event(time):
    return {"time": time, "name": f"e{time}"}


class GetPage(unittest.TestCase):
    def test_returns_events_and_cursor(self):
        client = FeedClient(server([[event(1)], [event(2)]]), page_size=1)
        self.assertEqual(client.get_page(), ([event(1)], 1))
        self.assertEqual(client.get_page(1), ([event(2)], None))

if __name__ == "__main__":
    unittest.main()
EOF
git init -q .
git add .
git -c user.name=dev -c user.email=dev@example.com commit -qm "Event feed client"
