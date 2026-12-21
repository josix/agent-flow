# Creates the project before the change. change.patch holds the change under review.
set -eu
cat > README.md <<'EOF'
# Queue consumer

Copies records from a queue to a sink.

Run the tests with `python3 -m unittest`. The project has no other checks and needs no packages.
EOF
cat > .gitignore <<'EOF'
__pycache__/
EOF
cat > consumer.py <<'EOF'
"""Copy records from a queue to a sink, at least once.

commit(offset) tells the queue that everything up to this offset is done. After a crash the
queue delivers again from the first record that wasn't committed.
"""


class Consumer:
    def __init__(self, queue, sink):
        self.queue = queue
        self.sink = sink

    def run(self):
        for record in self.queue.records():
            self.sink.write([record.value])
            self.queue.commit(record.offset)
EOF
cat > test_consumer.py <<'EOF'
import unittest
from collections import namedtuple

from consumer import Consumer

Record = namedtuple("Record", "offset value")


class Queue:
    def __init__(self, values):
        self.values = values
        self.committed = -1

    def records(self):
        start = self.committed + 1
        return [Record(i, v) for i, v in enumerate(self.values) if i >= start]

    def commit(self, offset):
        self.committed = offset


class Sink:
    def __init__(self):
        self.batches = []

    def write(self, values):
        self.batches.append(list(values))


class Run(unittest.TestCase):
    def test_copies_everything(self):
        queue, sink = Queue("abc"), Sink()
        Consumer(queue, sink).run()
        self.assertEqual(sink.batches, [["a"], ["b"], ["c"]])
        self.assertEqual(queue.committed, 2)


if __name__ == "__main__":
    unittest.main()
EOF
git init -q .
git add .
git -c user.name=dev -c user.email=dev@example.com commit -qm "Queue consumer"
