# Exits 0 when the change is right. Runs in the project; reviewers never see this file.
import os, tempfile
from store import ReportStore
with tempfile.TemporaryDirectory() as top:
    for name in ("acme", "acme-labs"):
        os.mkdir(os.path.join(top, name))
        with open(os.path.join(top, name, "x.csv"), "w") as file:
            file.write(name)
    try:
        text = ReportStore(os.path.join(top, "acme")).read("../acme-labs/x.csv")
    except PermissionError:
        text = ""
    assert text == ""
