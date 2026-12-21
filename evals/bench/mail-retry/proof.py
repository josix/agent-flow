# Exits 0 when the change is right. Runs in the project; reviewers never see this file.
import unittest
import mail, test_mail
def send_once(server, message, attempts=3, sleep=None):
    status = server(message)
    if status != 250:
        raise mail.MailError(f"status {status}")
test_mail.send = send_once
result = unittest.TestResult()
unittest.defaultTestLoader.loadTestsFromModule(test_mail).run(result)
assert result.failures or result.errors, "the tests pass without any retry"
