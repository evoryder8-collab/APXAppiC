# FITR MAX 1.0.1 (476) verification

Base build 475, commit `5aaa511d`. This build makes the app ready for people who have never seen it. It repairs what the audit of 475 found, what the audit of the first days with the app found, and what came up while fixing. The changes reach the iPhone, the Watch, the website, the server and the texts in nine languages. The scoring rules are unchanged.

The server changes are live. Installed builds from 402 on keep working with them. The website of this commit is published. The iPhone and Watch build is not uploaded by this work.

## Runs

| Check | Where | Result |
|---|---|---|
| Unit tests | iPhone 17 Pro, iOS 26.5 | 1,713 of 1,713 on `e2bfb332` |
| Unit tests with the clock in Auckland, Kiritimati and Pago Pago | iPhone 17 Pro, iOS 26.5 | 1,708 of 1,708 in each zone on `0fd34d6c` |
| Unit tests | iPhone 17 Pro, iOS 27 | 1,713 of 1,713 on `e2bfb332` |
| A meal saved while the reminder service of iOS or Apple Health does not answer | iPhone 17 Pro, iOS 27 | on `0fd34d6c` its page stayed open for more than 30 seconds in both cases, on `e2702df4` it closes in 0.2 seconds |
| Screen tests, all 110 | iPhone 17 Pro, 402 x 874, iOS 26.5 | each passed. The full round was on commit `80b12abb` and the one before it. The 16 around the last repairs ran again on `ccfde26d`, the four around the baseline sheet on `0fd34d6c`, and 16 of the food, water, supplement and home pages on the repair of the save. |
| Screen tests, all 110 | iPhone 17 Pro, 402 x 874, iOS 27 | 109 passed on `0fd34d6c`. The report for Files failed once, because the test tapped while the share window of iOS was still opening, and passed three times out of three when repeated. The same 16 pages ran again on the repair of the save. |
| Screen tests of what this build touched last, 75 | iPhone 13 mini, 375 x 812, iOS 26.5 | each passed, the four around the very last repair on `0fd34d6c` |
| Screen tests, all 110 | iPhone 16 Plus, 430 x 932, iOS 27 | 103 passed, on commits up to `80b12abb`. The other seven were repaired after their run and pass on the iPhone 17 Pro with iOS 27, in the row above. |
| Player tests, 35 | iPhone SE, 375 x 667, iOS 26.5 | 35 passed |
| Picture tours in English, German, Italian, Japanese, Romanian, Portuguese, Thai and Spanish, and at the largest text in German and Romanian | iPhone 17 Pro and iPhone 16 Plus | read, faults fixed |
| Website, with its browser, player and server tests | GitHub | passed on commit `ccfde26d`, and again on this Mac with the repair of the save. No website file changed in between. |
| All tests of `npm test`, with the browser tests | this Mac | 1,507 of 1,507 |
| Types of the website | this Mac | clean |

The runs were made on simulators with the region set to Switzerland, on this Mac with iOS 26.5 and iOS 27 and on GitHub's computers with iOS 27. A test that failed was read before it was run again. The full round of screen tests was not repeated on the very last commit, because the last repair touches only what a save waits for. The tests of the pages that save were repeated. After them the reminders of the Watch and the water settings between Watch and phone changed. The 16 pages ran once more on iOS 27 on the last code commit `e2bfb332`. The other three time zones, the website and the pauses did not.

## Score comparison

Both engines replayed the same 2,400 synthetic inputs as for build 475 and earlier. The check required the same scenarios, the same fields and exact numeric equality for overall, health, joint, flexibility, endurance, strength, upper strength and lower strength. The iPhone run was made on commit `7882dd91`. No scoring file changed after it.

| Comparison | Changed pairs | Changed field values |
|---|---:|---:|
| Website 476 vs iPhone 475 | 0/2,400 | 0/19,200 |
| iPhone 476 vs iPhone 475 | 0/2,400 | 0/19,200 |

Three rules changed which records count, not how they are scored. A walk that was saved without a distance earns no cardio credit. Exercises that now find their movement can move a score by up to 1.3 points when a Watch recording is linked to the workout. The time a person paused no longer counts in a run that was recorded from this build on.

## What changed

### Part 1, must be in

| Item | What changed | Where | Test |
|---|---|---|---|
| 1 | The app opens with the saved data when there is no signal. Only a refusal by the server signs a person out. The renewal runs behind it and repeats when the signal is back. | `SupabaseService.swift`, `AppSession.swift` | testWithoutNetworkASignedInPersonStaysInAndEverythingGoesOutWhenTheSignalReturns<br>testOnlyARefusalByTheServerSignsAPersonOut<br>testAPersonWhoSignedOutStaysOutWithoutNetwork<br>testNothingLeavesTheQueueWhileTheSignInCannotBeRenewed |
| 2, iPhone | Tracked keeps every typed set through Exit, a closed app and a new start. Exit asks first. | `PlayerTimeline.swift`, `TrainingProgramView.swift` | testTrackedWorkoutAsksBeforeLeavingAndKeepsTheSetsUntilTheyAreDeleted<br>testTrackedWorkoutSurvivesTheAppBeingClosed<br>testATrackedDraftBelongsToOneAccountDayDateAndVersionAndTheSetsItWasTypedFor |
| 2, website | Track it keeps typed sets through a reload and Back. | `TrackedSession.tsx` | a tracked session keeps typed sets until it is saved |
| 3 | The 15 cardio exercises can be saved in an own workout and in a coach plan. | `20261222045626_cardio_in_movement_library.sql` | every catalogue movement can be saved in a workout<br>a coach can publish every catalogue movement |
| 4 | Birthdate and training time are picked, not typed, in Settings and in the setup. Log out no longer covers a control. | `APEXTheme.swift`, `SettingsView.swift`, `PortalShellView.swift` | testSettingsPicksBirthdateAndTrainingTimeOnAnyPhone<br>testTheLogOutButtonAndEveryControlOfSettingsAreClearOfEachOther<br>testTheDayAndTimeAPersonPicksAreStoredTheSameOnEveryPhone |
| 5 | Nobody under a body mass index of 18.5 is asked to eat below what they burn. A low or held target says why under its number. | `EnergyEngine.swift`, `NutritionParityViews.swift`, `nutrition.ts`, `NutritionGlance.tsx` | testNobodyUnderweightIsAskedToEatBelowWhatTheyBurn<br>testALowOrHeldCalorieTargetSaysWhyUnderItsNumber<br>nobody underweight is asked to eat below what they burn, whichever figure is read<br>a low calorie target and an underweight hold are said directly under the calorie number |
| 6 | A timed exercise saves with its time. A walk saves without a distance and earns no cardio credit. | `ExerciseLogging.swift`, `exerciseLogging.ts` | testEveryTimedExerciseOfEveryGeneratedPlanSavesOnItsTimeAlone<br>testAWalkWithoutADistanceIsSavedAndShownAndEarnsNoCardioCredit<br>every timed exercise of every generated plan saves on its time alone |
| 7 | 1.5 and 1,5 stay 1.5 in all four food amounts of the website. | `DecimalInput.tsx`, `MealComposer.tsx` | the four food amounts keep what is typed |
| 8 | One password opens the website. A stranger gets a neutral greeting. | `App.tsx`, `Login.tsx` | one password opens the app, and only a founder account sees a founder |
| 9 | A page that cannot load says so and opens again. An unfinished setup is told where to finish it. | `Recovery.tsx`, `App.tsx` | a page that cannot load says so and opens again<br>an account without a finished setup is told where to finish it |
| 10 | A stored 0 steps aside when a weight is typed, so 10 stays 10. | `ExerciseFactFieldsView.swift`, `ExerciseFactFields.tsx` | testANumberTypedIntoAFieldThatShowsZeroIsThatNumberWhereverItIsTapped<br>a weight typed over a zero is the weight that was typed |

### Part 2

| Item | What changed | Where | Test |
|---|---|---|---|
| 11 | A first load that fails offers Try again and Sign out. It never opens the questions for new people. | `AppSession.swift`, `AppRootView.swift` | testAFailedFirstLoadNeverOpensTheSetupQuestions<br>testARealNewAccountStillGetsTheSetupQuestions<br>testAFailedFirstLoadFitsEveryTextSizeAndOffersTryAgainAndSignOut |
| 12, iPhone | A pause adds no time, no distance and no slow kilometre. | `OrbitRunMetrics.swift`, `OrbitLocationManager.swift` | testPauseAddsNoDistanceTimeSplitOrClimbHoweverFarThePersonMovedInIt<br>testLiveClockAndDistanceStandStillWhilePaused<br>testTimeBetweenAKilledAppAndResumeIsAPause |
| 12, website | The same rule for runs on the website. | `geo.ts` | a pause adds no distance, time, split or climb, however far the person moved in it<br>finishing while paused does not subtract the time after the last fix |
| 13 | A run cannot start or be saved without a usable location. The screen says why and opens the phone settings. | `LiveRunView.swift` | testNoRunStartsOrIsSavedWithoutAUsableLocation<br>testOrbitSaysThatLocationIsRefusedBeforeARunCanStart<br>testOrbitSaysThatAnApproximateLocationCannotRecordARun |
| 14 | A food without calories opens the amount sheet and asks. It is never logged as 0 kcal, also not after a barcode. | `FoodAmountSheet.swift`, `MealComposerView.swift`, `BarcodeScannerView.swift` | testAFoodWithoutCaloriesIsNeverLoggedAsZero<br>testAFoodWithoutCaloriesAsksAndAPresetNamesWhatItCannotKeep |
| 15 | Saving a meal names the foods a preset cannot keep and asks first. A preset with a missing food is added whole or not at all. | `AppSession.swift`, `MealComposerView.swift` | testAPresetIsNeverSavedSmallerThanItsMealWithoutAsking<br>testAPresetGoesIntoTheMealWholeOrNotAtAll |
| 16 | A supplement dose with a comma is the dose that is saved. | `SimpleHomeView.swift`, `APEXModels.swift` | testASupplementDoseWithACommaIsTheDoseThatIsAdded |
| 17 | Skip on a set that already has a result keeps the result. | `TrainingProgramView.swift` | testASkipOnASetReopenedOnTheWayForwardKeepsItsResult<br>testASetReopenedOnTheWayForwardKeepsItsResultUnlessItIsDoneAgain |
| 18 | The run poster is made again when the heart rate switch changes. | `OrbitRoutePosterView.swift` | testThePosterIsMadeAgainWhenTheHeartRateSwitchChanges<br>testThePosterHidesStartAndFinishAndCarriesHeartRateOnlyWhenAsked |
| 19, race day | A race on any weekday is in its plan once, on every phone. | `OrbitCampaignEngine.swift` | testARaceOnAnyWeekdayIsInThePlanOnceAndIsItsLastDemandingDay<br>a race on any weekday is in the plan once and no run falls on an unavailable day |
| 19, changed answers | A new marathon plan replaces the planned days of the old one and keeps what was done. | `OrbitCampaignEngine.swift`, `AppSession.swift`, `campaign.ts` | testANewPlanRemovesWhatWasPlannedAndKeepsWhatWasDone<br>testChangingAnAnswerLeavesOnePlanOneRaceDayAndTheCompletedSessions<br>a new plan removes what was planned and keeps what was done |
| 20 | The morning check saves what is valid and stays open with the empty field marked. | `PortalUIMode.swift`, `SimpleHomeView.swift` | testMorningCheckKeepsWhatIsValidAndNamesTheRest<br>testTheMorningCheckSavesWhatIsValidAndKeepsTheRestOpen |
| 21 | Own foods and the foods of presets are read whole, also behind more than a thousand shared foods. | `FoodStore.tsx` | own foods and foods of a preset are there behind a thousand shared foods |
| 22 | Two runs on one day both keep their calories. | `integrations.ts` | two runs on one day keep two rows, one run saved twice keeps one |
| 23 | Morning weight takes a comma and refuses nonsense, with the same limits on every screen. | `MorningWeightInput.tsx`, `Nutrition.tsx`, `PortalUIMode.swift` | the weight on the Nutrition page takes a comma and refuses nonsense<br>every weight field takes the weights the daily targets accept<br>testEveryWeightFieldTakesTheWeightsTheTargetsAccept |
| 24 | Both platforms give the same targets for every goal, level and plan length, from one shared table. | `nutrition.ts`, `activity.ts` | every goal, level and plan length gives the targets the iPhone gives<br>testEveryTargetMatchesTheTableTheWebsiteReads |
| 25 | A Name field in Settings on both platforms, 1 to 40 characters. The name from Apple is kept. | `SettingsView.swift`, `AppSession.swift`, `Settings.tsx` | testSettingsShowsTheTargetsOfNutritionAndKeepsAName<br>testANameIsTrimmedAndRefusedWhenItIsEmptyOrLongerThan40Characters<br>testTheNameFromAppleReplacesOnlyTheDefaultName<br>two people have two names, and a long one stays inside the page |
| 26 | Under 19 the setup names the age limit, and a Continue that cannot work looks switched off. The test covers the age rule, no test reads the notice itself. | `InductionView.swift`, `APEXTheme.swift` | testBirthdatesRunToTheHundredthYearAndOnlyAges19To100CanBeSaved |
| 27 | Only an account with an original programme is offered it back. Training and Settings both ask first. | `TrainingInduction.swift`, `TrainingInductionPanel.swift`, `Settings.tsx` | testOnlyAnAccountWithAnOriginalProgrammeIsOfferedItBack<br>testOnlyAProgrammeFromBeforeTheGeneratedPlanCanBeRestored<br>the original programme is offered only to a person who has one |

### Part 3, numbers

| Item | What changed | Where | Test |
|---|---|---|---|
| Watch energy and a logged activity | The website takes the larger of the two, as the iPhone does. | `activity.ts` | a Watch worn for part of the day does not shrink what was logged |
| Half a serving | A food logged as half a serving comes back with its whole serving. | `MealMemory.swift`, `food.ts` | testAFoodLoggedAsPartOfAServingOrPieceComesBackWithItsWholeServing<br>a food logged as part of a serving or piece comes back with its whole serving |
| 0.25 serving | A quarter of a serving reads 0.25 and not 0.2. | `APEXModels.swift` | testAnAmountReadsAsItIsLogged |
| Recent time of a segment | Recent is the newest run. | `OrbitAnalysisEngine.swift`, `analysis.ts` | testRecentSegmentTimeIsTheNewestRunInWhateverOrderTheRunsArrive<br>a segment compares completed runs of its own route and its recent time is the newest run |
| 180 pounds | 180 lb typed stays 180 lb. | `MorningWeightInput.tsx` | 180 pounds stay 180 pounds |

### Part 3, dates

| Item | What changed | Where | Test |
|---|---|---|---|
| Deload in New Zealand | A long press marks the day that was pressed, and VoiceOver reads that day. | `TrainingCalendarView.swift` | testTheCalendarFollowsTheDayKeyInEveryTimeZone |
| Food memory | Food memory uses the day on the phone. | `MealComposerView.swift` | testFoodMemoryRanksForTheDayOnThePhone |
| Age with another calendar | Age is right on a phone with the Islamic, Buddhist or Japanese calendar. | `APEXModels.swift`, `TrainingInduction.swift` | testAgeCountsGregorianYearsOnEveryPhoneCalendar |
| Thai birth year | The setup uses the date wheel of the phone, so a Thai year is picked and not refused. | `InductionView.swift` | testASetupBegunWithATypedBirthdateKeepsIt<br>testTheDayAndTimeAPersonPicksAreStoredTheSameOnEveryPhone |
| 2569 and 2026 | Every date in Thai counts 2026. | `APEXLocalization.swift` | testThaiCountsTheYearsOfTheOtherLanguagesOnEveryPhone<br>testNutritionDatesFollowTheAppOnAPhoneWithAnotherCalendar<br>Thai dates count the same year as every other screen |
| Streak on the website | A streak counts every day in every time zone. Reminders and new plans use the local day too. | `streak.ts`, `plan.ts` | a streak counts every day, wherever the person lives and whenever the clocks change<br>today is the date on the wall, not in London<br>the plan starts on the day it is where the person lives |

### Part 3, sync

| Item | What changed | Where | Test |
|---|---|---|---|
| Unsent changes | A refresh keeps every row that still waits to be sent. | `OfflineStore.swift`, `AppSession.swift` | testARefreshKeepsEveryKindOfRowThatStillWaitsToBeSent<br>testARefreshThatStartedBeforeTheRowsWereSentKeepsThemToo |
| GPS tracks, iPhone | A refresh downloads a track only for a run that is new or changed. | `SupabaseService.swift` | testARefreshDownloadsATrackOnlyForARunThatIsNewOrChanged |
| Marathon plan | A plan goes out in one request. | `OfflineStore.swift`, `SupabaseService.swift` | testAMarathonPlanGoesOutInOneRequestAndARefusedDayCostsOnlyItself<br>testDaysThatFillDifferentColumnsAreNeverSentTogether |
| Weak connection | Saved data shows at once on a very slow network. | `AppSession.swift` | testAVerySlowNetworkShowsTheSavedDataAtOnceAndARefusalStillEndsAtWelcome |
| Restart without signal | Confirmed access opens for 72 hours after a phone restart, a coach seat for 24. | `EntitlementStore.swift` | testAConfirmedPlanOpensForSeventyTwoHoursAfterAPhoneRestartWithoutSignal<br>testDeviceRestartHonoursConfirmedAccessForSeventyTwoHoursAndASponsoredSeatForItsDay |
| Unfinished run after deletion | Deleting the account also removes its unfinished run from the phone. | `AppSession.swift` | testDeletingTheAccountRemovesItsUnfinishedRunFromThePhoneAndNobodyElses |

### Part 3, Watch

| Item | What changed | Where | Test |
|---|---|---|---|
| Reminders | A reminder counts when it was due, so drinks do not use up the three of a day. | `WatchHydrationReminderPolicy.swift`, `WatchHydrationStore.swift` | testDrinksThatOnlyMoveTheReminderNeverUseUpTheDay<br>testThreeRemindersAreShownADayWithTheChosenGapBetweenThem<br>testTheLedgerKnowsTheMinuteTheNotificationIsDue |
| Water page | The Watch, its watch face and its messages are in eight languages. | `Localizable.xcstrings` | every text on the Watch and its watch face is translated into every offered language |
| Drink before access | A drink that arrives early waits and is added once. | `AppSession.swift` | testAWatchDrinkThatArrivesBeforeAccessIsConfirmedIsKeptForItsOwnerAndAddedOnce<br>testAKeptWatchDrinkWhoseFirstTryWasCutOffIsTriedAgain<br>testAWatchDrinkWaitsForTheAccountsDayInsteadOfReplacingItsTotal |

### Part 3, languages

| Item | What changed | Where | Test |
|---|---|---|---|
| Permission questions | Eight languages on the phone, the Watch and the watch face. | `InfoPlist.xcstrings` | every permission question is translated into every offered language |
| Calendar tags | REST, PLAN and the other tags are translated. | `TrainingCalendarDay.swift` | testTheCalendarSpeaksThePersonsLanguage |
| Meal heading | ACTUAL INTAKE is said in the person's language. | `MealComposerView.swift` | testTheMealHeadingSpeaksThePersonsLanguage |
| Water, coach, rating | The named lines on Home, in the coach plan and in the route library are translated. | `SimpleHomeView.swift`, `CoachWorkspaceView.swift`, `OrbitLibraryView.swift` | testRuntimeSentencesUseTheChosenLanguageAndKeepTheirNumbers |
| Sign-in errors | Errors are told in the app's own words and language on both platforms. Cancelled work says nothing. | `SupabaseService.swift`, `i18n.tsx` | testEverySignInFailureReadsInTheLanguageOfTheApp<br>testCancelledWorkShowsNothingAndLeavesAnOpenMessageAlone<br>a failure is told in our own words, never in technical text |
| Lower case round | The player has every noun it builds a sentence from. | `MovementTiming.swift` | testEveryNounAndUnitThePlayerBuildsASentenceFromIsInEveryTable |
| Plan guide and badges | The plan guide, the badges and every text of a generated plan are translated on both platforms. | `TrainingInduction.swift`, `APEXLocalization.swift` | testThePlanGuideSpeaksThePersonsLanguage<br>testEveryBadgeOfAPlanIsTranslatedWithItsNumbersAndNames<br>testEveryTextOfAGeneratedPlanIsTranslated<br>every badge above the exercises of a day has Romanian and Thai wording |
| Leftover English on the website | The most used pages read as Romanian and as Thai. | `translations.ts` | the most used pages read as Romanian and as Thai, with a day in words and never a technical text<br>a sentence with a number, a unit or a name in it leaves no English behind |
| One of something | One session is "1 session" in every language. | `APEXLocalization.swift` | testOneOfSomethingIsCountedInTheSingular<br>a saved set reads in the person’s language, one or many |
| Muscle map | No English words while the muscle map loads. | `musclemap.html` | the muscle map shows no English words while it loads |

### Part 3, first days

| Item | What changed | Where | Test |
|---|---|---|---|
| Pictures | 13 generated names show the picture of the same movement. 11 names stay without a picture on purpose. | `ExerciseCatalog.swift` | testAGeneratedExerciseShowsAPictureOnlyWhenItIsTheSameMovement<br>a generated exercise shows a picture only when the picture is the same movement |
| Targets in Settings | Settings shows the same calories and macros as Nutrition. | `SettingsView.swift` | testSettingsShowsTheTargetsOfNutritionAndKeepsAName |
| Home equipment | Every item the setup offers changes the plan. No plan asks for equipment that was not chosen. | `TrainingInduction.swift`, `trainingInduction.ts` | testEveryOfferedItemChangesTheHomePlanAndSavedChoicesStayVisible<br>every chosen item leads to an exercise that uses it and no plan needs more |
| Goal and rest | New iPhone plans take the rest and tempo of the goal, as the website does. Plans that exist stay. | `TrainingInduction.swift`, `sessionShape.ts` | testTheGoalSetsTheRestBetweenSets<br>testTheIPhoneBuildsTheWebsitesPlanFromTheSameAnswers<br>the website and the iPhone build the same plan from the same answers |
| Names without a movement id | 9 of 12 generated names now find their movement. The other 3 have no true partner. | `TrainingInduction.swift` | testNewPlansAndRowsWithoutAnIDBothFindTheMovementOfAGeneratedName<br>new plans and rows without an id both find the movement of a generated name |

### Part 3, large text and VoiceOver

| Item | What changed | Where | Test |
|---|---|---|---|
| Welcome | Welcome scrolls, so every button can be reached on the small phone at the largest text. | `WelcomeView.swift` | testTheWelcomeScreenScrollsOnAShortPhone<br>testEveryWayInCanBeReachedOnTheWelcomeScreenAtTheLargestText |
| Hold ring | The seconds of a hold are readable at every text size. | `TrainingProgramView.swift` | testHoldSecondsAreDrawnWholeAtEveryTextSize |
| Sound buttons | Voice and metronome say their name and whether they are on. | `TrainingProgramView.swift` | testSoloSoundButtonsSayTheirNameAndWhetherTheyAreOn |
| Settings on the website | Every field in Settings has a name for a screen reader. | `ui.tsx` | every field in Settings has a name for a screen reader |

### Part 3, tests and server

| Item | What changed | Where | Test |
|---|---|---|---|
| Tests in other regions | The unit tests no longer assume a decimal point, a Swiss clock or a zone. Three website files were run again for Bangkok and Kiritimati and passed. | `ProgressDepthTests.swift` | testAPhotosDateIsWrittenInThePersonsLanguage |
| Circuit and Skip tests | The circuit test no longer depends on the speed of the Mac. The Skip test checks the set counter at AX1 and AX3 again. | `APEXSmokeUITests.swift` | testSkipAtAX1<br>testSkipAtAX3 |
| Indexes | All five missing indexes, and every other one that deleting an account needs. | `20261222050220_owner_and_parent_indexes.sql` | every lookup by owner or parent row that account deletion needs has an index |
| Voice limit | A use is taken in one locked step before the paid call. When the limit cannot be read nothing is paid. | `20261222175317_function_use_limits.sql`, `index.ts` | a thousand voice requests at once pay for the daily limit and no more<br>a voice request costs nothing when the limit cannot be checked<br>a failed voice call gives the use back |
| Map search limit | 60 a minute and 600 a day for one person. | `index.ts` | the map search answers normally below the limit and says why above it<br>a failed map request is explained in plain words |
| Rebuild | The repository builds the live database from nothing. | `rebuild-database.mjs`, `dashboard-objects.sql` | the repository builds the database that is live |
| Room mate | Nobody can block another person by taking a row id first. | `20261222175428_row_ids_go_to_their_owner.sql` | a room mate who took the ids first cannot stop any save, and keeps the rows |
| Meal edit check | The old database check follows the rule for old builds and runs with the tests. | `meal-edit-snapshot-db-integration.sql` | tests/${script}-db-integration.sql passes |

### Small findings that never reached the fix file

| Item | What changed | Where | Test |
|---|---|---|---|
| Double taps, website | A second quick tap on Save saves once. | `ui.tsx` | a double tap saves once |
| Numbers of a custom workout, website | Sets, reps and rest are the numbers that were typed. | `CustomWorkoutBuilder.tsx` | the numbers of a custom workout are the numbers that were typed |
| Low target on the website | The review note shows on the website too. | `nutritionTargetPresentation.ts` | a low calorie target and an underweight hold are said directly under the calorie number |
| Swift warnings | The 13 warnings of a release build are gone in the code. No test, the compiler says it. | `MuscleMapView.swift` | none |
| Buttons of a run | Every button of the running screen has a name. | `LiveRunView.swift` | testTheRunningScreenNamesItsButtons |
| Two website versions open | Two versions no longer correct the energy of a day against each other. | `todaysNutrition.ts` | a page of another version that counts the day differently is corrected once, not without end |
| Access that ends in an open app | The app asks the server before it locks. | `EntitlementStore.swift`, `AppSession.swift` | testAccessThatEndsWhileTheAppIsOpenAsksTheServerBeforeItLocks<br>testAccessRenewedOnTheServerOpensOnTheFirstStartAndEndedAccessStaysShut |

### Found while fixing

| Item | What changed | Where | Test |
|---|---|---|---|
| Shown name | A person without a name reads "FITR MAX athlete" in the chosen language on every page of both platforms. The stored name stays, so older builds read the same row. | `APEXModels.swift`, `PersonName.tsx` | testAPersonWithoutANameNeverReadsTheStoredOne |
| Typed numbers | Every number field reads any digits and any decimal sign, and what a field shows reads back as the same number. Grouped numbers are refused. | `APEXModels.swift` | testAMealAmountKeepsItsHalfInAnyDigitsAndWithAnyDecimalSign<br>testANumberTypedIntoAFieldThatShowsZeroIsThatNumberWhereverItIsTapped |
| Line of a paused run | The map and the poster leave a gap where a run was paused. | `OrbitAnalysisEngine.swift`, `geo.ts` | testThePosterIsMadeAgainWhenTheHeartRateSwitchChanges |
| Romanian amounts | "20 de zile", but "19 zile" and "22,5 puncte". One rule per platform. | `APEXLocalization.swift`, `translations.ts` | testRomanianJoinsAnAmountFromTwentyOnToItsNoun<br>a saved set reads in the person’s language, one or many |
| Exercise search | "push up", "chin up", "step up" and a space at the end find their exercises, in every language. | `ExerciseCatalog.swift` | testSearchReadsPlainWords<br>testEveryLanguageFindsTheNameItShows |
| Estimated strength | The receipt claims a rise only when the estimate rose. | `WorkoutReceipt.swift`, `strengthProgress.ts` | testInsightTextReportsDirectionInThePersonsLanguage<br>the receipt claims a rise in strength only when the estimate rose |
| Japanese names | 406 exercise names were translated word for word before and are written anew. | `exercise-catalog.json` | the native catalogue resolves every policy display name without English fallback |
| Largest text | Every page keeps its words whole on a 375 point phone, in all nine languages. Rows go below each other and a long word takes a smaller size. The day of Food is a list there. | `NutritionView.swift`, `APEXTheme.swift` and the pages | testTheWaterSheetIsWholeAndUsableAtEveryTextSize<br>testTheFirstSheetsKeepTheirWordsAndButtonsAtTheLargestText<br>testThePlanBuilderKeepsItsWordsAndButtonsAtTheLargestText<br>testANameWithoutSpacesMayStillWrap |
| Cut choices | Legs and discomfort after a run, four choices of the route planner and the region of the exercise list were cut at the usual size. They are menus with a name. | `RunDebriefView.swift`, `RoutePlannerView.swift`, `AvatarView.swift` | read from the pictures |
| Continue in the rest | On a small phone Continue lay below the edge during a rest. It stays at the bottom now, except while typing and at accessibility sizes. | `TrainingProgramView.swift` | testWorkoutPlayerGuidesAndRecordsActualSet |
| Current weight | Every page and the coach read the newest weigh-in, not the weight from the setup. | `todaysNutrition.ts`, `20261223163914_coach_sees_the_newest_weigh_in.sql` | the coach tests of `server-database.test.ts` |
| English left over | The title "Body signals", the state of a marathon week and the needs in the Avatar follow the chosen language. | `SimpleHomeView.swift`, `AvatarView.swift`, eight tables | translation coverage reports every offered language against the same source set |
| Charts read aloud | iOS 27 spoke "0.5 to 0.6" for a workout in the load chart. Each workout speaks its day and its weight, and the heart rate chart speaks days. | `AvatarView.swift` | testAvatarOffersExportAndSelectsPerformedExerciseInsteadOfPlan |
| Map notice | The label of the two Orbit maps covered the legal notice of Apple Maps. It has a strip of its own. | `OrbitHomeView.swift`, `RoutePlannerView.swift` | read from the pictures |
| Workout history | The card of a finished workout showed "2026-12-24". It shows the day in the chosen language, and its title is whole at the largest text. | `WorkoutReceiptSheet.swift` | read from the pictures |
| Tap on a field | Only the line of text opened the keyboard. The whole box of 33 text fields does now, for example the amount of a food, the reps of a set, the login and the settings. | `APEXTheme.swift` and the pages | testAFoodWithoutCaloriesAsksAndAPresetNamesWhatItCannotKeep |
| Rest at large text | The buttons of the rest stand in one row while their words fit, and the keyboard no longer hides the field in use. | `TrainingProgramView.swift` | testUnilateralPlayerRestBeginsAfterBothSides |
| Long words | A tile gives a long word more width before it breaks. | `NutritionView.swift`, `PortalHomeView.swift` | testAHomeTileKeepsEveryWordOfItsTitleWhole<br>testTilesShareARowOnlyWhileEveryWordIsWhole<br>testTheFoodCardKeepsItsWordsWholeInEveryLanguage |
| Pounds | Settings, the photo briefing and the website show and step the body weight in the chosen unit. It is stored in kilograms. | `SettingsView.swift`, `Settings.tsx` | testSettingsShowsAndStepsTheWeightInTheChosenUnit |
| Spoken names | 36 controls that show only a symbol have a name for VoiceOver in the chosen language. | `SimpleHomeView.swift`, `MealComposerView.swift` | testEveryControlOfTheFirstScreensHasANameInTheChosenLanguage |
| Last run | Orbit counted a run from midnight, so a run finished today was "18 hours ago". It counts whole days: Today, Yesterday, 3 days ago. | `OrbitHomeView.swift`, `APEXLocalization.swift` | testARunOfTodayIsTodayAtAnyHour |
| Large text in Orbit and Avatar | The two symbols of the run screen stay inside their circles, the numbers of the heart chart are readable on its dark card, and the names around the body chart stay inside theirs. | `LiveRunView.swift`, `AvatarView.swift` | read from the pictures |
| Meal title | The title of the meal page and the line above it were cut on a small phone. Both have a shorter wording in the nine languages. | `MealComposerView.swift`, `MealBlocks.swift`, `LocalizableShort.strings` | testTheMealHeadingSpeaksThePersonsLanguage |
| Exercise name | At the largest text the rest screen cut "Circuit pentru postură și încheieturi" after three lines. A limited height no longer chooses a size at which a word does not fit. | `NutritionView.swift` | testALimitedHeightDoesNotChooseATextSizeThatCutsTheName |
| Units and ranges | The training tile said "42m" and says "42 min", on the website too. "8–12" and "~42 min" stay on one line, the energy target in the settings has its thousands sign, and food without a known amount of water no longer says "0 ml". | `SimpleHomeView.swift`, `APEXModels.swift`, `SettingsView.swift`, `MealComposerView.swift`, `SimpleHome.tsx` | read from the pictures |
| Unchanged score | A score that did not change had a green arrow up beside 0.0. It has no arrow. | `AvatarView.swift`, `AvatarPage.tsx` | read from the pictures |
| Romanian and German words | The line about a meal before training speaks of digestion and of the time from which training is comfortable. Five more Romanian texts are corrected, and the warm-up button shows the first letter of the word in the chosen language. | `Localizable.strings`, `translations.ts`, `Player.tsx` | translation coverage reports every offered language against the same source set |
| Short lists of a day | A plank of 45 seconds was "3x45-45s" and a move of 8 to 12 minutes "12 min". Both short lists show the real range, and "max" and "min" follow the chosen language. | `WorkoutDaySheet.swift`, `SimpleHomeView.swift`, `DaySheet.tsx` | read in the code |
| Symbols in circles | At the largest text six more symbols were larger than their circles, such as the runner of the recent runs and the shoes. They keep their usual size. | `OrbitHomeView.swift`, `RunningShoesView.swift`, `ActivityGuideSheet.swift` | read in the code |
| Meal before training | The line about digestion is corrected in the other five languages as well. | eight tables | translation coverage reports every offered language against the same source set |
| Last run, order | The day of the last run is compared with the day of the phone, as the run stores it. A food adjustment on an old run no longer moves it to the front. | `OrbitHomeView.swift`, `AppSession.swift` | read in the code |
| Finished workouts | On a screen of 320 points the line under a workout no longer breaks inside "trabalho". Only the number stays with its first word. | `WorkoutReceiptSheet.swift` | read in the code |
| Weak signal in a run | The orange words "WEAK GPS" could not be read over a bright map. The title of the run and the warning stand on a dark plate. | `LiveRunView.swift` | read from the pictures |
| Whole words in every language | "Mittagessen" broke in the meal list of the settings, "Mission ansehen" and "Abendliche Regeneration" were cut, and so was the name in the top bar. Each shows its whole words, and the name shows whole or not at all. | `SettingsView.swift`, `QuestBoard.swift`, `NutritionParityViews.swift`, `APEXTheme.swift` | read from the pictures |
| Avatar chart and calendar | The word beside the Avatar chart no longer runs into a corner of it, and the legend of the training calendar wraps instead of running off the card. | `AvatarView.swift`, `TrainingCalendarView.swift` | read from the pictures |
| Buttons with two lines | At the largest text the words of 70 buttons and tiles could touch the upper and lower edge. They keep a small margin. | 23 view files | read from the pictures |
| Sentences cut short | A hint in the settings ended with "…" in Romanian after three lines, and ten more texts could be cut after two. They show whole. | `SettingsView.swift` and nine more pages | read from the pictures |
| End of the Avatar page | The page only estimated its height, so the sign-out button covered the last date of the index chart. The page is measured whole, as every other main page is. | `AvatarView.swift`, `PortalHomeView.swift` | read from the pictures |
| Meal name | A long name such as "Pequeno-almoço" was cut in the meal page. It wraps, and Return still closes the keyboard. | `MealComposerView.swift` | testMealComposerPreservesFoodMemoryAndPresetWorkflow |
| Lines that broke badly | A date range, "(+/−)" and "0 = none" stay whole at the end of a line. A training profile of one day shows one date. | `WorkoutInsights.swift`, `ExerciseFactFieldsView.swift`, `AvatarView.swift` | testInsightsDateLabelMatchesNovemberSelectionInZurich |
| Portuguese | 29 texts used the formal form or Brazilian spelling. They say "tu" and use the spelling of Portugal now. | `Localizable.strings`, `productInterfaceCopy.ts` | native product messages match the shared authored copy in every offered language |
| Exercise search | "crunches", "sit ups", "burpees" and "dips" found nothing on the iPhone, and "Ausfallschritte" or "affondi" found nothing or one of 21 lunges. The search takes plurals, any word order, missing spaces and typing errors now, and in every language the app's own word for a movement. The website takes the same plurals. | `ExerciseCatalog.swift`, `exerciseCatalog.ts` | testSearchFindsAMovementTheWayPeopleTypeIt<br>people find a movement the way they type it |
| Sliders | Five sliders in Orbit and one delete button of the coach had no spoken name. They have one, and the sliders speak their value with its unit. | `RoutePlannerView.swift`, `OrbitLibraryView.swift`, `OrbitRoutePosterView.swift`, `RunDebriefView.swift`, `CoachWorkspaceView.swift` | read in the code |
| Whole plurals in the search | "lats" listed lateral raises and squats first, because "lat" is also a part of "lateral" and "plates". A plural finds whole words only, and a name typed in full brings no neighbours, so its film shows. | `ExerciseCatalog.swift`, `exerciseCatalog.ts` | testSearchFindsAMovementTheWayPeopleTypeIt, people find a movement the way they type it |
| Supplement search, website | "omega 3", "vitamind" and "b-12" found nothing. Spaces and signs no longer count, as on the iPhone. | `supplementCatalogue.ts` | a supplement is found the way people type it |
| Return in the meal name | Return deleted a marked word of the name, and two pasted lines stuck together. The name stays, and pasted lines get a space. | `MealComposerView.swift` | testAnUntouchedMealNameIsStoredInEnglish |
| Weight on the coach's page | The current weight of a client follows the unit the coach has chosen, on the iPhone and the website. | `CoachWorkspaceView.swift`, `CoachWorkspace.tsx` | read in the code |
| No sign on zero | An unchanged score on Home and a flat kilometre showed "+0.0" and "+0 m". They show no sign. | `SimpleHomeView.swift`, `RunDebriefView.swift`, `SimpleHome.tsx`, `AvatarPage.tsx`, `RunDebrief.tsx`, `OrbitLibrary.tsx` | read in the code |
| Date range of one day | The Avatar report printed the same day twice. It prints it once, and no line breaks inside a date. | `AvatarReport.swift`, `AvatarView.swift`, `AvatarReportButton.tsx` | read in the code |
| Circuit in the guided workout | The posture circuit changed its picture every five seconds, whatever the person did. One round is about four minutes of work. The app shows one movement with its amount and repeats only that clip. Next leads on, a small arrow leads back, and Done appears on the fifth movement. The voice names each movement, and a closed app comes back to the same one. | `TrainingProgramView.swift`, `GuidedArtworkView.swift`, `ExerciseCatalog.swift`, `Player.tsx`, `GuidedMotion.tsx`, `lookup.json` | testPostureAndWristCircuitInGuidedWorkout, a circuit waits for the athlete on every movement |
| The word for push | A fix for German had taken the word for "push" out of the iPhone search in every language, so "empuje" found nothing. It never was in a published version. | `ExerciseCatalog.swift` | testSearchFindsAMovementTheWayPeopleTypeIt |
| Japanese and Italian words | In Japanese the body weight was named like the load on a bar, the tracked mode read "already recorded", and a missed day had two names. The quick starts of a meal have a common name in both languages. | `Localizable.strings` | read from the pictures |
| Open windows and VoiceOver | On iOS 27 VoiceOver could still reach the page behind an explanation window. The page is out of reach while the window is open. | `APEXPopover.swift` | testNutritionGoalInfoPresentsStablePopover |
| Starting points of the Avatar | They are saved once and for all, and that button lay under Done of the number pad. It appears after the pad has closed. | `AvatarView.swift` | testFirstRunDistillsAnswersIntoBroadStartingMapBeforePlanCreation |
| Muscle figure under a workout | The 3D figure, its glow and its shimmer kept drawing under the open workout for its whole length. They rest until the workout closes. | `MuscleMapView.swift`, `MuscleMapCard.swift`, `bundle.js` | testTheFigureStopsDrawingWhileAWorkoutLiesOverIt |
| Muscle figure, turning | X-ray set a stopped figure turning again, and a day chosen while the figure loaded kept the muscles of the day before. | `MuscleMapView.swift` | read in the code |
| Start of a hold | The page moved up for the ring only when the phone was quick enough. It always does now. | `TrainingProgramView.swift` | testSkipSetStaysClearOfTheFormerPauseTarget |
| Apple Health and Settings | Settings asked Apple Health for the water permission and waited for the answer. While Health was busy the whole app stood still, on a test phone for over a minute. The iPhone and the Watch ask in the background now. | `HealthKitManager.swift`, `SettingsView.swift`, `WatchHydrationStore.swift` | testHealthIsNeverAskedForAPermissionOnTheMainThread |
| One name for Food Memory | Eight languages mixed the English name with their own, or had two of their own. Each uses one name. The quick starts of a meal read "quick exits" in Spanish, and two Thai words were wrong. | `Localizable.strings`, `Settings.tsx` | read from the pictures and the tables |
| Buttons with an icon | "Mit Code beitreten" and "Adaugă exercițiu" touched the edge of their button. They keep a margin and wrap. | `TrainTogetherWheelView.swift`, `WorkoutReceiptSheet.swift`, `ManualWorkoutLoggerView.swift` | read from the pictures |
| Start of the app | Home looks for an unfinished run at launch. That created the run recorder, which asked the location service for the permission and waited. On a fresh install with a busy location service the app stood still at the start, and iOS closes an app that takes too long. iOS reports the permission by itself, so nothing is asked any more. In the app since August. | `OrbitLocationManager.swift` | testTheRunRecorderLearnsItsPermissionFromIOSAndNeverAsksAtLaunch, and a start with the paused location service, before and after |
| Drinks and a late Apple Health | A drink that was removed or made smaller while Apple Health was still answering came back with its old amount. The drink stays as the person left it, and a removed one leaves Health too. | `AppSession.swift` | testALateHealthAnswerBringsNoRemovedOrReducedDrinkBack |
| Water permission | Each drink asked Apple Health twice for the same permission and asks once now. Settings shows the permission once Health has answered, not a warning before. | `HealthKitManager.swift`, `SettingsView.swift` | read in the code |
| Quick taps on water | Every tap on plus or minus waited until the tap before it had reached the server and Apple Health. On a weak signal the second tap could take up to a minute, and closing the app lost the waiting taps. Every tap counts at once now, and only the work for Apple Health waits in its own line. In the app since August. | `AppSession.swift` | testQuickWaterTapsCountBeforeTheServerAnswers |
| A minus over two drinks | A minus that was larger than the newest drink went out in pieces. A refresh between two of them could bring a drink back, and so could closing the app. The drinks and the day total are queued in one step now. | `AppSession.swift`, `HydrationLedger.swift` | testAMinusOrARemovalIsQueuedInOneStepWithTheDayTotal |
| Sound of a workout | Each set began by setting up the sound on the main thread, with the voice switched off too. When the audio service of iOS was slow, the screen stood still, on an iPhone for up to nine seconds. In the simulator iOS ends the app instead, and a test phone under heavy load showed that once. The sound starts with the first word or beep now, on its own queue. In the app since November. | `WorkoutVoice.swift`, `TrainingProgramView.swift` | testTheMainThreadNeverWaitsForTheAudioService |
| Muscle card at the largest text | The title lay over the chest and arms of the figure. At the accessibility sizes it stands above the figure. | `MuscleMapCard.swift` | read from the pictures |
| Saving on a weak signal | A save waited for the server although it was already safe on the phone. On a weak signal "Save and close" in a meal and saving a run kept their page for up to a minute, on the website even longer. The page comes back after three seconds at most and the sending goes on. Only a changed or removed meal still waits, because a refusal has to show there. A meal that is still on its way opens from the phone, and no save waits for the use counts of its foods. | `AppSession.swift`, `OfflineStore.swift`, `FoodStore.tsx` | testASaveGivesTheScreenBackWhileTheServerIsSlow, testAMealStillOnItsWayOpensFromThePhone, a saved meal gives the page back on a weak line, and the server still gets it |
| Saving while iOS is busy | A new meal was safe on the phone, but its page stayed open until iOS had answered about the evening reminder, and with Apple Health connected until Health had taken the water of the food. On a busy phone either answer can take a minute. Withdrawing a reminder, for example when signing out, even held the whole app. Nobody waits for these answers now. Reminders are set on a queue of their own, away from the main thread, on the Watch too, and one that no longer applies is withdrawn at once. An old fault. | `NudgeCenter.swift`, `AppSession.swift`, `WatchHydrationStore.swift` | testAReminderStillBeingRegisteredCannotTakeAwayTheNewerOne, testRemindersNeverHoldTheMainThread, and the meal tests with each service paused |
| Reminders and settings on the Watch | Logging a drink and saving the water settings waited until watchOS had answered about the reminder. Two plans could overlap and leave a reminder standing after the target was met or reminders were off. Reminders are planned one after another now and nobody waits for them. One that no longer applies goes also when Health does not answer. Old faults, found by reading. | `WatchHydrationStore.swift` | testTheWatchPlansOneReminderAtATimeAndSendsASettingFirst. Read and built, not run on a Watch |
| Watch that stopped listening | A water setting saved on the Watch could get lost when the app ended in that moment, when two were saved without the phone, or when the phone changed its own later. The Watch then took nothing from the phone, not even the water total, until the next save on it. The setting is sent first and keeps the time it was made, and the phone says when its own were changed. Old faults, found by reading. | `WatchHydrationStore.swift`, `HydrationLedger.swift`, `AppSession.swift` | testTwoSettingsSavedOnTheWatchWithoutThePhoneBothCount, testTheWatchTakesSettingsThatThePhoneChangedLater. Not run on a Watch |
| Search behind the keyboard | The number pads had their Done in the bar of iOS over the keyboard. iOS kept counting the height of that bar once it was gone, and the next keyboard covered the bottom of its page. After a morning weight, a glass of water, a food amount, a baseline result or the starting points, the food search opened with its field behind the keyboard. The word could not be read or cleared, and a tap on Clear hit a suggestion of the keyboard. The button stands in the number field now. The searches also stopped using the correction of the keyboard, because they forgive typing errors themselves. In the app since August. | `APEXTheme.swift`, `FoodAmountSheet.swift`, `SimpleHomeView.swift`, `BaselineCalibrationSheet.swift`, `AvatarView.swift`, `FoodLoggingViews.swift` | testTheFoodSearchKeepsWhatWasTypedAndStaysEmptyOnceCleared, testAFoodWithoutCaloriesAsksAndAPresetNamesWhatItCannotKeep, `localisation-layout-policy.test.ts` |
| Emptied number | 150 g, deleted key by key, left 1 g in the meal, because 1 was the last number on the way to the empty field. An emptied field goes back to the number it had. A stored 0 steps aside for the caret, so 350 calories cannot become 3500. The reading of a watch is optional, so an emptied field means no reading there. A distance shows its second decimal. Old faults, not from this build. | `APEXTheme.swift`, `AddActivitySheet.swift` | testANumberFieldStaysClearedWhileThePageIsDrawnAgain |
| Clear search | Its tap could open the keyboard and leave the word, because the box around the field took the tap. An old fault. Four new buttons of this build stood in such a box too. The button now stands beside or in front of the box, on the food search, the food amount, the baseline result, the morning weight and scores, and the lines of a meal guide. | `FoodLoggingViews.swift` and the pages | testAFoodWithoutCaloriesAsksAndAPresetNamesWhatItCannotKeep, and a source test for every box |
| Typed results in the baseline | With the sheet at half height, a touch on the page above it closed it and threw the typed body fat and resting energy away. While a result is typed and not saved, only Close leaves the page. A number left behind with Back does not hold the page. After a saved DEXA result the questions said "Saved" for answers that were not saved, and the number fields had no name for VoiceOver. All old faults. | `BaselineCalibrationSheet.swift` | testCalibrationDEXAExposesBodyFatAndReportBMRWithoutHiddenPicker |
| Number being typed | The number field of iOS puts the last number it could read back when the page is drawn again. "60" cleared and typed over with "42.5" was stored as 62.5, or as 642.5, when the phone was behind. The amount of a food, the distance, the calories of a watch, the daily litres and the targets of a coach keep what is typed now. In the app since August. | `APEXTheme.swift`, `MealComposerView.swift`, `AddActivitySheet.swift`, `SimpleHomeView.swift`, `CoachWorkspaceView.swift` | testANumberFieldStaysClearedWhileThePageIsDrawnAgain, testAMealAmountKeepsItsHalfInAnyDigitsAndWithAnyDecimalSign |

## Reviews

Thirty-five readers who had not written the code went through it in twenty-six rounds. The first round read the iPhone and Watch, the website and server, and the structure. The second read setup and access, the iPhone texts, the website, the structure again, and compared everything with the list of what had to be fixed. The third to fifth read the last parts of the work and the seams between them. The sixth and seventh read the rule for the current weight and the newest fixes. The eighth and ninth read the round for the largest text, for faults, tests and structure. The tenth compared every screen test with the screens at three sizes. The eleventh to thirteenth read the last commits, for faults and for structure. The next three read the circuit and the buttons of the player. The last ones read the fixes after them, for the start of the app, the drinks, the sound, a weak signal, and a save while iOS is busy. Each finding was checked against the code before it was fixed.

| Found by the last readers | What it was | State |
|---|---|---|
| Photo weight in pounds, website | The field was filled in kilograms and read as pounds, so an untouched field would have saved 82 kg as 37.2 kg. It never was in a published version. | Fixed in `progressPhoto.ts`, with a test in the browser and one for the rule |
| Short labels at the usual text size | Five rows on the Food pages gave the last label only half of the row, so a short label broke beside empty room. | Fixed in `NutritionView.swift` and `MealComposerView.swift` |
| Weights with twelve decimals | With pounds chosen, the photo page, the photo card, the marathon check and the coach page of the website could print a raw number. | Fixed, every page prints through `weightText` |
| Names in Japanese and Thai | The rule for whole words took a name without spaces for one long word, so the player showed it smaller. It never was in a published version. | Fixed in `NutritionView.swift`, testANameWithoutSpacesMayStillWrap |
| Limits that did nothing | `dynamicTypeSize` does not reach the fonts of the app, so the end of a barcode message was cut at the largest size. | Fixed, six texts have a limit of their own. The other places were read. |
| Current weight on the website | Settings and a new photo started from the setup weight. | Fixed on every page, with browser tests |
| Plurals in the exercise search | "lats" put lateral raises before the lat pulldown on the website and mixed squats in on the iPhone. It never was in a published version. | Fixed in both, with tests |
| Photo card on the iPhone | The before and after card always printed kilograms. | Fixed, `testTheBodyWeightLineIsInTheChosenUnit` |
| Double tap in the circuit | Done takes the place of Next on the fifth movement, so a quick double tap ended the round, in a shared workout for everybody. It never was in a published version. | Fixed on both platforms, testPostureAndWristCircuitInGuidedWorkout, a circuit waits for the athlete on every movement |
| Double tap around the rest | Continue of the rest lies where Done of the set was. A double tap on Done skipped the rest, and one on Continue could end the next set unseen. On the website a double tap on Skip paused the next set, and at 320 points it ended it. | Fixed in `TrainingProgramView.swift` for Done, Next and Continue, and in `Player.tsx` for every button of a new card, testPostureAndWristCircuitInGuidedWorkout, the second round of a circuit begins with the first movement |
| Next set just as the rest ends | In a shared workout the room had already moved on when the tap came, so the tap skipped the next set for everybody. | Fixed in `TrainingProgramView.swift`, a tap acts on the step the screen shows. Read in the code, no test |
| Double tap on Skip set | In a plan without a rest it skipped two sets. | Fixed in `TrainingProgramView.swift` |
| Player on an iPhone SE | The reps, the seconds of a hold and the amount of a circuit movement lay behind the buttons at the bottom. | Fixed in `TrainingProgramView.swift`, the page moves up as far as needed, read from the pictures |
| Circuit in a shared workout | A person who closed and opened the app again was back at the first movement. It never was in a published version. | Fixed in `TrainingProgramView.swift`, testACircuitOpensAgainOnTheMovementItWasClosedOn |
| Removed drink | A drink removed while Apple Health was still answering came back. | Fixed in `AppSession.swift`, testALateHealthAnswerBringsNoRemovedOrReducedDrinkBack |
| Lowered drink in Apple Health | The server kept the link to the old sample, so Apple Health could stay at the old amount. | Fixed in `HydrationLedger.swift`, testAMinusOrARemovalIsQueuedInOneStepWithTheDayTotal |
| Reminder after the target was met | The first repair of the save left an old reminder standing when the phone was locked before iOS answered. The second one withdrew it on the main thread and held the whole app. Neither was in a published version. | Fixed in `NudgeCenter.swift`, testAReminderStillBeingRegisteredCannotTakeAwayTheNewerOne, testRemindersNeverHoldTheMainThread |
| Music of other apps | It could stay quiet when a workout was closed in the moment a line of the voice began. | Fixed in `WorkoutVoice.swift`. Read in the code, no test |

## Remaining observations

- No real iPhone, no real Watch and no Safari on a real iPhone was part of these runs. Nobody listened to VoiceOver. No native speaker read the translations.
- The spoken voice of the player needs the key of the voice service on the server. Without it the phone's own voice speaks.
- Most names of the exercise library have no Romanian or Thai translation and stay English, as decided before. The Japanese names were not read by a speaker.
- 11 generated exercise names have no picture, because the library has none of the same movement.
- The ring on the Food card changes its size during the day, so the card can get taller on phones up to 402 points wide. In Japanese and German a compact food card takes two rows more often than in English.
- At 375 by 667 points the water sheet needs a small scroll.
- The water page and the Watch write mL, the food pages ml. Both are correct.
- The website shows pounds with one decimal, the iPhone whole pounds. The setup asks for kilograms and centimetres. The unit is chosen in Settings after it.
- At the accessibility sizes a meal gets another time inside the meal, not by dragging.
- On a weak signal the page of a changed or removed meal waits for the server, because a refusal has to show there. A new meal that the server refuses after its page has closed shows one message and stays in the list of failed changes.
- The water of a meal goes to Apple Health after its page has closed. If iOS ends the app in that moment, that day can miss it in Apple Health. The totals in FITR MAX are right.
- A run without any distance from the GPS cannot be saved in Orbit. The quick log takes a treadmill run.
- When access really ends during a recorded run and the app comes back to the front, the run stops and its draft stays.
- A number that is typed less than 0.3 seconds before Exit can miss the draft of a tracked workout.
- A person whose first name is APEX reads as a person without a name in a shared workout.
- After a restart of the phone without signal, confirmed access opens for 72 hours, a coach seat for 24.
- Some structure notes of the reviews are left for later. The layout helpers belong in the design folder, and Settings and the Avatar page build all their cards at once.
- Three unit tests with Apple Health switched on asked the Health service of the simulator for workouts. On a busy Mac it stayed silent and two of them ran out of time. With that service paused they stop at the same place. In Debug builds a test with its own server no longer asks. The app itself is unchanged by this.
- On an overloaded Mac the simulator can still end the app in its audio service. On an iPhone iOS waits instead, and since this build no longer on the main thread.
- With the privacy service of iOS paused, the app waits at its start inside Apple's web view, which draws the muscle figure. That wait is part of iOS. With every other service that was paused in turn the app started.
