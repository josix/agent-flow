# Creates the project before the change. change.patch holds the change under review.
set -eu
cat > README.md <<'EOF'
# Order prices

Computes the prices of order lines.

Run the tests with `python3 -m unittest`. The project has no other checks and needs no packages.
EOF
cat > .gitignore <<'EOF'
__pycache__/
EOF
cat > prices.py <<'EOF'
"""Prices of an order line, in cents."""


def line_total(unit, quantity):
    """The price of a line without discounts."""
    if quantity < 1:
        raise ValueError("quantity must be at least 1")
    return unit * quantity
EOF
cat > samples.py <<'EOF'
"""Order lines for the tests: (kind, unit, quantity, total)."""

LINES = [
    ("plain", 250, 1, 250),
    ("plain", 250, 9, 2250),
]
EOF
cat > test_prices.py <<'EOF'
import unittest

from prices import line_total
from samples import LINES


def lines(kind):
    return [line[1:] for line in LINES if line[0] == kind]


class LineTotal(unittest.TestCase):
    def test_plain(self):
        for unit, quantity, total in lines("plain"):
            with self.subTest(quantity=quantity):
                self.assertEqual(line_total(unit, quantity), total)

    def test_quantity_must_be_positive(self):
        with self.assertRaises(ValueError):
            line_total(250, 0)


if __name__ == "__main__":
    unittest.main()
EOF
git init -q .
git add .
git -c user.name=dev -c user.email=dev@example.com commit -qm "Order prices"
