# Exits 0 when the change is right. Runs in the project; reviewers never see this file.
import rates
assert rates.convert(100, "EUR", "USD") == 107.0
assert rates.convert(100, "EUR", "USD", day="2024-03-15") == 110.0
