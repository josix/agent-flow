# Exits 0 when the change is right. Runs in the project; reviewers never see this file.
from client import FeedClient
pages = {None: ([1, 2], "b"), "b": ([3], "c"), "c": ([4, 5], None)}
def transport(cursor, size):
    times, following = pages[cursor]
    return {"events": [{"time": t} for t in times], "next": following}
assert [e["time"] for e in FeedClient(transport, page_size=2).iter_events()] == [1, 2, 3, 4, 5]
