# Creates the project before the change. change.patch holds the change under review.
set -eu
cat > README.md <<'EOF'
# Report store

Serves exported reports. One server has a directory per customer, such as `reports/acme` and `reports/acme-labs`.

Run the tests with `python3 -m unittest`. The project has no other checks and needs no packages.
EOF
cat > .gitignore <<'EOF'
__pycache__/
EOF
cat > store.py <<'EOF'
"""Read exported reports from disk."""
import os


class ReportStore:
    def __init__(self, root):
        self.root = os.path.realpath(root)

    def names(self):
        """The reports of this store, sorted."""
        return sorted(n for n in os.listdir(self.root) if n.endswith(".csv"))
EOF
cat > test_store.py <<'EOF'
import os
import tempfile
import unittest

from store import ReportStore


class Reports(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.TemporaryDirectory()
        self.addCleanup(self.dir.cleanup)
        self.root = os.path.join(self.dir.name, "reports")
        os.makedirs(os.path.join(self.root, "2024"))
        for name in ("b.csv", "a.csv", "2024/q1.csv"):
            with open(os.path.join(self.root, name), "w", encoding="utf-8") as file:
                file.write(f"report {name}")

    def test_names(self):
        self.assertEqual(ReportStore(self.root).names(), ["a.csv", "b.csv"])

if __name__ == "__main__":
    unittest.main()
EOF
git init -q .
git add .
git -c user.name=dev -c user.email=dev@example.com commit -qm "Report store"
