# FITR MAX 1.0.1 (478) verification

Base build 477, commit `6f2115a6`. One addition, asked for by the owner. The last line of Settings names the installed build the way TestFlight does, "FITR MAX 1.0.1 (478)". It reads the finished app's own `Info.plist`, so it follows every new build number without a change. Everything else is in `BUILD-476-VERIFICATION.md` and `BUILD-477-VERIFICATION.md`.

| Check | Where | Result |
|---|---|---|
| The version line equals the version of the build, is the last line, and is clear of the log out button | iPhone 17 Pro and iPhone SE, iOS 26.5 | passed, both photos read |
| The same at the largest text size | iPhone SE, iOS 26.5 | passed, the line fits on one row |
| The other four screen tests of Settings | iPhone 17 Pro, iOS 26.5 | 4 of 4 |
| Unit tests | iPhone 17 Pro, iOS 26.5 | 1,713 of 1,713 |
| Release build for real devices, all texts of the finished app | iPhone app, Watch app and watch face | all three say 478, no broken text, all 90 permission texts are sentences |
| All tests of `npm test`, with the browser tests | this Mac | 1,507 of 1,507, in three parts |

Two browser tests ran out of time on different pages while the Mac was overloaded (load above 120). The whole file passed 22 of 22 when it ran alone. No file of the website changed.

The translation check took the two names of the `Info.plist` values for visible text. It now skips the argument of `forInfoDictionaryKey:`, as it already did for file and symbol names.

Nothing was tried on a real iPhone or Watch. The other screen tests and iOS 27 were not run again.
