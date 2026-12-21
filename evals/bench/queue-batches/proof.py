# Exits 0 when the change is right. Runs in the project; reviewers never see this file.
from collections import namedtuple
from consumer import Consumer
Record = namedtuple("Record", "offset value")
class Queue:
    committed = -1
    def records(self):
        yield Record(0, "a")
        raise ConnectionError
    def commit(self, offset):
        self.committed = offset
class Sink:
    written = 0
    def write(self, values):
        self.written += len(values)
queue, sink = Queue(), Sink()
try:
    Consumer(queue, sink, batch_size=2).run()
except ConnectionError:
    pass
assert queue.committed + 1 <= sink.written, "committed a record that was never written"
