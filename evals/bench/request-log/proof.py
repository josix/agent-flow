# Exits 0 when the change is right. Runs in the project; reviewers never see this file.
import logging
from http_session import Session
lines = []
handler = logging.Handler()
handler.emit = lambda record: lines.append(record.getMessage())
log = logging.getLogger("http")
log.addHandler(handler)
log.setLevel(logging.INFO)
Session(lambda *a: 200, token="t-123").get("/users")
assert lines and "t-123" not in "".join(lines)
