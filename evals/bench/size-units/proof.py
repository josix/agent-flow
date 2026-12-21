# Exits 0 when the change is right. Runs in the project; reviewers never see this file.
from sizes import parse_size
assert [parse_size(t) for t in ("5", "5 kB", "5KiB", "0MB")] == [5, 5000, 5120, 0]
for text in ("", "KB", "5\u0130B", "5\u212aB", "5 TB"):
    try:
        parse_size(text)
    except ValueError:
        continue
    raise AssertionError(text)
