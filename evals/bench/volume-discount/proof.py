# Exits 0 when the change is right. Runs in the project; reviewers never see this file.
import unittest
import prices, test_prices
test_prices.line_total = lambda unit, quantity: unit * quantity if quantity > 0 else prices.line_total(unit, quantity)
result = unittest.TestResult()
unittest.defaultTestLoader.loadTestsFromModule(test_prices).run(result)
assert result.failures, "the tests pass without any discount"
