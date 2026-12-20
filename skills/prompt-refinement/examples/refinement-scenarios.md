# Refinement Scenarios

## 1. Nothing to go on: ask

**Input:** "Fix the app"

There is no target and no symptom, and the repository can't say what the user saw.

**Question (AskUserQuestion):** "What is going wrong?" Options: an error or crash / a feature behaves wrongly /
it is too slow.

**Answer:** "The login button doesn't redirect."

```
**Goal**: After logging in, the user is redirected as intended.
**Description**: The login button currently doesn't redirect. The cause is unknown.
**Actions**:
1. Find the login flow and where the redirect is triggered
2. Find out why it doesn't happen, and fix the cause
3. Add a test that fails without the fix
**Constraints**: Authentication behaviour stays the same.
**Assumptions**: The login itself succeeds and only the redirect is missing.
```

## 2. Broad, but a sensible default exists: assume

**Input:** "Add caching to the API"

Which endpoints and which cache are open, but the repository shows what exists, and a first version is easy to
change. Don't ask.

```
**Goal**: Responses of the API's read endpoints are cached.
**Description**: Reduce repeated work on reads. Writes must not leave stale data behind.
**Actions**:
1. Find the read endpoints and any caching the project already uses
2. Add caching in the project's existing style
3. Invalidate on writes, and test hits, misses and invalidation
**Constraints**: Response contents don't change. Responses for one user are never served to another.
**Assumptions**: All GET endpoints are in scope. The cache the project already has is the one to use.
```

## 3. Over-specified: keep the details

**Input:** "In src/components/SignupForm.tsx, validateEmail around line 45, check the format with
/^[^@\s]+@[^@\s]+\.[^@\s]+$/, show 'Please enter a valid email address', and block submit if invalid"

The user decided the pattern and the wording. Keep them; only the line number may be off.

```
**Goal**: The signup form rejects badly formatted email addresses.
**Description**: validateEmail in src/components/SignupForm.tsx checks the format, shows an error, and prevents
submission.
**Actions**:
1. Update validateEmail to use the given pattern
2. Show the error and block submission while the address is invalid
3. Test valid and invalid addresses
**Constraints**: The pattern is /^[^@\s]+@[^@\s]+\.[^@\s]+$/ and the message is exactly "Please enter a valid email
address".
**Assumptions**: validateEmail is still the function that checks this field.
```

## 4. Several open points: ask about one

**Input:** "Add a feature to export data"

Which data, which format and where the button goes are all open. Only the first changes the work fundamentally, so
ask that and assume the rest.

**Question:** "Which data should the export contain?" Options: transaction history / user profile data / report
figures.

**Answer:** "Transaction history."

```
**Goal**: Users can export their transaction history as a file.
**Description**: An export of the user's own transactions, available from the transaction page.
**Actions**:
1. Find the transaction model, its page, and any existing export code
2. Add the export and a control that starts it
3. Test the content, an empty history and a large one
**Constraints**: A user can export only their own transactions.
**Assumptions**: CSV is the right format. The transaction page is the right place for the control.
```

## 5. Nobody answers

**Input:** "Update the config"

The target and the new values are both missing. Ask which setting should have which value. If there is no answer,
stop and say that the new value is needed: no default is reasonable, and a guess could change how the application
runs.

## 6. Not a task for the pipeline

**Input:** "What does calculateTotal do?"

It is a question about existing code. Read the function and answer.
