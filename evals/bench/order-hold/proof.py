# Exits 0 when the change is right. Runs in the project; reviewers never see this file.
from order import Order
order = Order()
order.advance()
order.hold()
order.hold()
order.release()
assert order.state == "paid", order.state
