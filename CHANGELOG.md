# Changelog

Format: newest first. Only what exists in the repository. "Offline" means checked with the command line tools, not in Studio.

## Unreleased

### Added

* Vehicle physics core with tire, engine, drivetrain, aero and assists, with offline tests.
* Virtual proving ground for simulated performance values.
* Core runtime services with offline tests.
* Damage, failure and repair model with offline tests.
* Player profiles with session-locked storage and visit handling (load, autosave, release), workshop and dealer rules, race referee and rewards. Pure code with offline tests, not wired into the server yet.
* Garage, dealer and workshop texts in German, English and Japanese with a completeness test.
* Seven fictional cars, 52 functional tuning parts, vehicle records and data export.
* Roblox runtime: chassis adapter, proving ground, touch controls, HUD, server checks. Builds and type-checks only.
* Pinned toolchain and one-command check.
* Registry of 100 roles, task graph with 10 quality gates, event log and offline dashboard.
* GitHub workflows for checks and for publishing with dry run as default.

### Not verified yet

* No part has run in Roblox Studio or on a device.
* Core passed its independent review (offline). Damage passed as well. Physics fixes and vehicles are under review; the Roblox runtime is being corrected after two reviews.
* Nothing has been published to Roblox.
