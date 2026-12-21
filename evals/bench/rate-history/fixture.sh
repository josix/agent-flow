# Creates the project before the change. change.patch holds the change under review.
set -eu
cat > README.md <<'EOF'
# Exchange rates

Converts amounts between currencies.

Run the tests with `python3 -m unittest`. The project has no other checks and needs no packages.
EOF
cat > .gitignore <<'EOF'
__pycache__/
EOF
cat > memo.py <<'EOF'
"""Remember the results of slow lookups."""
import functools


def remember(*names):
    """Keep results per value of the named parameters. Parameters that aren't named don't count."""
    def wrap(function):
        results = {}

        @functools.wraps(function)
        def inner(**given):
            key = tuple(given.get(name) for name in names)
            if key not in results:
                results[key] = function(**given)
            return results[key]

        inner.forget = results.clear
        return inner
    return wrap
EOF
cat > rates.py <<'EOF'
"""Exchange rates."""
from memo import remember

TABLE = {
    ("EUR", "USD"): [("2024-01-01", 1.10), ("2024-07-01", 1.07)],
    ("USD", "JPY"): [("2024-01-01", 141.0), ("2024-07-01", 161.0)],
}


@remember("base", "quote")
def rate(*, base, quote):
    """The latest rate from base to quote."""
    return TABLE[base, quote][-1][1]


def convert(amount, base, quote):
    """Convert an amount at the latest rate, rounded to cents."""
    return round(amount * rate(base=base, quote=quote), 2)
EOF
cat > test_rates.py <<'EOF'
import unittest

import rates


class Convert(unittest.TestCase):
    def setUp(self):
        rates.rate.forget()

    def test_latest_rate(self):
        self.assertEqual(rates.convert(100, "EUR", "USD"), 107.0)

if __name__ == "__main__":
    unittest.main()
EOF
git init -q .
git add .
git -c user.name=dev -c user.email=dev@example.com commit -qm "Exchange rates"
