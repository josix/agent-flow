# Exits 0 when the change is right. Runs in the project; reviewers never see this file.
import copy
import config
before = copy.deepcopy(config.DEFAULTS)
settings = config.load({"http": {"retries": 0}})
assert settings["http"] == {**before["http"], "retries": 0}
settings["http"]["hosts"].clear()
assert config.DEFAULTS == before
