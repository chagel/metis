# Tests That Prove Nothing

For each bug the PR fixes and each rule it adds, ask whether the test would fail
without the change. Common ways it wouldn't:

- It calls the function directly, and the bug would be in the wiring. A test that runs
  `purge()` and another that only sees the job complete both pass when the job's
  handler is empty. Go through the queue or the route, then check the stored result.
- An assertion was loosened or rewritten to fit the new behavior, and the PR doesn't
  say why.
- It waits for a fixed time and hopes that two operations overlapped. Wait for the
  state itself, for example the second query blocked on the first one's lock.
- It shares a database with other test files and deletes or counts rows it didn't make.
- It covers the allowed caller and not the refused ones.
