Shared test cases run by both editions, so the Mac (Swift) and Windows (JavaScript) code can't quietly drift apart:

- `ask.json` — Ask PortHop requests and what they should open (`Tests/EngineTests.swift` and `windows/test/golden.js`).
- `already.json` — a folder with earlier copies and a phone's photos: how many are there already, how many are new, and the room they need.
- `filesort.json` — the file browser's sort orders, and reading an iPhone's and an Android phone's file dates.
- `trouble.json` — what each failure message is put down to, and the title and steps shown for it. `mac` and `windows` hold the steps that differ.
- `patterns.json` — custom folder patterns and the folder each should give.
- `wipecheck.json` — Wipe Check: what is on the two phones, and the list, headline and last steps each should give.

Dates are local calendar days. Add a case here and both test suites pick it up.
