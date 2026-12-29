# Signing the lock screen and the home screen widgets of FITR MAX

The app now carries one more program, the extension `APEXWidgets`. It draws the running workout on the lock screen and the two widgets on the home screen. Apple must know it before TestFlight takes the build.

## What Apple needs

| Identifier | State | App Groups |
|---|---|---|
| `ch.apexperformance.APEX` (the app) | exists | **new here**: switch on, choose the group below |
| `ch.apexperformance.APEX.widgets` (the extension) | **new** | switch on, choose the group below |
| `ch.apexperformance.APEX.watchkitapp` and `.watchkitapp.widgets` | exist | no change |

Group: `group.ch.apexperformance.APEX`. The two Watch programs already ask for it, so it should exist. The extension needs no other capability. The workout on the lock screen needs no capability and no push key, only `NSSupportsLiveActivities` in the app's `Info.plist`, which is set. The sentences for Siri and the Shortcuts app are part of the app itself and need no capability and no identifier.

## Steps

1. Certificates, Identifiers & Profiles, Identifiers: check that the group `group.ch.apexperformance.APEX` is there.
2. Open `ch.apexperformance.APEX`, switch on App Groups, choose the group, save. HealthKit and Sign in with Apple stay as they are.
3. Create the App ID `ch.apexperformance.APEX.widgets` (explicit, not a wildcard). Switch on App Groups, choose the same group.
4. Profiles for the App Store: make one for the extension, and make the one of the app again, because step 2 makes the old one invalid. The Watch profiles stay.
   With automatic signing, Xcode or `xcodebuild archive -allowProvisioningUpdates` can do steps 2 to 4 itself, if the account that is signed in may manage identifiers.
5. `ios/APEXNative/Tools/TestFlightExportOptions.plist` signs automatically, so nothing has to be added there.
6. App Store Connect needs no new app and no new screenshots.

## Check before the upload

In the archive, `APEX.app/PlugIns/APEXWidgets.appex` must be there. Then:

    codesign -d --entitlements - APEX.app
    codesign -d --entitlements - APEX.app/PlugIns/APEXWidgets.appex

Both must name `group.ch.apexperformance.APEX`. Version and build number come from `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION`, for all programs at once. The numbers stand in the project settings (Debug and Release) and in `project.yml`, nowhere else.

On the iPhone, after the first start of the new build: add the widget "Next step". It must show a step and not "Open FITR MAX". If it says "Open FITR MAX" although the person is signed in, the group is missing in one of the two signatures.

## If the signing gives trouble

- Only the group makes trouble: the app and the workout on the lock screen work without it. The widgets then say "Open FITR MAX" for ever, so do not ship them like that. Use the next point.
- Leave the whole layer out: `python3 ios/APEXNative/Tools/leave-widgets-out.py .` from the root of the project, before the archive. Do not commit the result. It takes the extension out of the app, and the group and the lock screen key with it. The files stay in the project. The app then asks Apple for exactly what the build before asked for.
