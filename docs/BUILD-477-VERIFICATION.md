# FITR MAX 1.0.1 (477) verification

Base build 476, commit `967b8c47`. One repair, no other change to the app. Everything else is in `BUILD-476-VERIFICATION.md`.

Build 476 brought the permission questions in eight languages, but its catalogues had no English entry. Xcode then ships the name of the key as the English text. People with an English phone were asked with "NSHealthShareUsageDescription" instead of a sentence, in 7 questions on the iPhone, 2 on the Watch and 1 on the watch face. Apple reported it as ITMS-90738. The policy test had asked for the eight languages only.

| Check | Where | Result |
|---|---|---|
| All texts of the finished app, looking for the name of a key shown as text | Release build for real devices | none in 477, the same check finds 10 in the 476 that was uploaded |
| Permission questions, 10 questions in 9 languages | Release build for real devices | all 90 are sentences, the English ones equal `Info.plist` |
| The question about the location, as iOS shows it | iPhone 17 Pro, iOS 26.5 | `openFreeRun` reads the sentence now. Two tests that use it passed, the photo was read |
| Unit tests | iPhone 17 Pro, iOS 26.5 | 1,713 of 1,713 |
| All tests of `npm test`, with the browser tests | this Mac | 1,507 of 1,507 |

The policy test now asks for the English text too and compares it with `Info.plist`. It fails on 476. The questions for Health, camera and photos were read in the finished app, not opened on a phone. Nothing was tried on a real iPhone or Watch. The other screen tests and iOS 27 were not run again, because no code of the app changed.
