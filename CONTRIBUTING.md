# Contributing

Run `python3 tools/check_catalog.py` from the repository root before opening a pull request. For workout edits, explain the intended training use, time budget and target units. Update the spec table and preset revision together; history must retain the revision actually ridden. Submit original workout descriptions and data you have permission to distribute under the repository license.

For trainer behavior, include macOS version, app revision, trainer family, firmware, exact actions, observed result and whether the session used simulated or physical hardware. Remove serial numbers, pairing identifiers and personal ride files. Include a synthetic reproduction where practical.

For the Swift implementation, keep BLE transport, workout timing, scoring and persistence independently testable. Add a regression case when changing command ordering, scoring, migrations or recovery. Run the shared IntervalRoom scheme and the Swift package tests before submitting changes. Hardware compatibility entries require a recorded integrated ride.
