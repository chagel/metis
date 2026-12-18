# Browser State: React, TanStack Query, Forms, Dates

## Typed text is the user's data

Follow each input through a refusal, a slow answer, a second save and leaving the page.
Losing what someone typed is data loss.

- The form clears, closes or drops its draft before the server has accepted the write.
- A helper that shows the error and swallows it: `await save(); clear()` then clears
  after a refusal too. Check what the helper returns or throws.
- The record changes hands or becomes read-only during the save, and the input
  disappears with its text.
- A refetch or live update resets a field that someone is typing in.
- A draft is kept per component and not per record, so it shows up on the next record.
- A half-typed value is saved: a date field passes through year 0002, or empty.
- Escape or navigation closes a field without saving or asking.

## Answers that come late

- **Two saves in flight.** Can a second save start while one is waiting (button still
  enabled, leaving a field saves)? Then A's late answer can show "Saved" for B, put A's
  value back, or clear an edit made since. Comparing values doesn't help when the old
  value was typed again: tie each answer to its request, or allow one save at a time.
- The same after switching tab, section or record and back.
- **Optimistic edits.** A refusal puts the old value back and says so. The early value
  looks as the server will store it. With TanStack Query, `onMutate` cancels running
  queries for that key, or an older fetch overwrites the edit. Rolling back to a
  snapshot also undoes another edit made since.

## Start-up and missing scripts

- A request that the app waits for before it renders needs a time limit and must
  survive an answer that isn't JSON, or the page stays blank.
- A prerendered form works before its script does: the browser then sends a GET with
  the fields in the URL. Keep it disabled until the script runs, or give it a real POST.

## Dates

- "Today", "overdue" and date inputs use the person's saved time zone, not the server's
  or the device's. An instant such as a deadline is compared as an instant.
- Tests need a time near midnight in two zones, and a day when the clocks change if the
  zone has one.

## React

- State copied from props or a query in an effect: it goes stale and overwrites edits.
- An effect without cleanup whose result lands after the input changed.
- A control that shows a fallback as if it were the saved choice. Clicking the selected
  option then saves nothing.
- A control for something the server will refuse, with no message when it does.
