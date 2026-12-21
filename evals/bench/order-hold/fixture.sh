# Creates the project before the change. change.patch holds the change under review.
set -eu
cat > README.md <<'EOF'
# Orders

Tracks the state of an order. Support staff and the fraud check can both change it.

Run the tests with `python3 -m unittest`. The project has no other checks and needs no packages.
EOF
cat > .gitignore <<'EOF'
__pycache__/
EOF
cat > order.py <<'EOF'
"""The life of an order: new -> paid -> packed -> shipped."""

NEXT = {"new": "paid", "paid": "packed", "packed": "shipped"}


class OrderError(Exception):
    pass


class Order:
    def __init__(self):
        self.state = "new"

    def advance(self):
        """Go to the next state."""
        if self.state not in NEXT:
            raise OrderError(f"a {self.state} order can't advance")
        self.state = NEXT[self.state]
EOF
cat > test_order.py <<'EOF'
import unittest

from order import Order, OrderError


def order_in(state):
    order = Order()
    while order.state != state:
        order.advance()
    return order


class Advance(unittest.TestCase):
    def test_whole_life(self):
        order = order_in("shipped")
        with self.assertRaises(OrderError):
            order.advance()


if __name__ == "__main__":
    unittest.main()
EOF
git init -q .
git add .
git -c user.name=dev -c user.email=dev@example.com commit -qm "Orders"
