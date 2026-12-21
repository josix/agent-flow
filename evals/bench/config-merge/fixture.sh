# Creates the project before the change. change.patch holds the change under review.
set -eu
cat > README.md <<'EOF'
# Settings

Loads settings with defaults.

Run the tests with `python3 -m unittest`. The project has no other checks and needs no packages.
EOF
cat > .gitignore <<'EOF'
__pycache__/
EOF
cat > config.py <<'EOF'
"""Settings with defaults."""

DEFAULTS = {
    "region": "eu",
    "http": {"timeout": 30, "retries": 2, "hosts": ["a.example", "b.example"]},
}


def load(user):
    """The defaults, with the settings of the user on top."""
    return {**DEFAULTS, **user}
EOF
cat > test_config.py <<'EOF'
import unittest

from config import DEFAULTS, load


class Load(unittest.TestCase):
    def test_defaults(self):
        self.assertEqual(load({}), DEFAULTS)

    def test_user_value_wins(self):
        self.assertEqual(load({"region": "us"})["region"], "us")


if __name__ == "__main__":
    unittest.main()
EOF
git init -q .
git add .
git -c user.name=dev -c user.email=dev@example.com commit -qm "Settings"
