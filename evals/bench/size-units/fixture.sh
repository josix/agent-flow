# Creates the project before the change. change.patch holds the change under review.
set -eu
cat > README.md <<'EOF'
# Sizes

Reads sizes from settings.

Run the tests with `python3 -m unittest`. The project has no other checks and needs no packages.
EOF
cat > .gitignore <<'EOF'
__pycache__/
EOF
cat > sizes.py <<'EOF'
"""Read sizes such as 10MB from settings."""


def parse_size(text):
    """The number of bytes in a plain number such as "2048"."""
    text = text.strip()
    if not (text.isascii() and text.isdigit()):
        raise ValueError(f"not a size: {text!r}")
    return int(text)
EOF
cat > test_sizes.py <<'EOF'
import unittest

from sizes import parse_size


class ParseSize(unittest.TestCase):
    def test_plain_number(self):
        self.assertEqual(parse_size(" 2048 "), 2048)

    def test_not_a_size(self):
        for text in ("", "-1", "ten", "1.5", "\u0661"):
            with self.subTest(text), self.assertRaises(ValueError):
                parse_size(text)


if __name__ == "__main__":
    unittest.main()
EOF
git init -q .
git add .
git -c user.name=dev -c user.email=dev@example.com commit -qm "Sizes"
