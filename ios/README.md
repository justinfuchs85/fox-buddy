# Fox Buddy for iPhone: the habit den

Narmeset on your iPhone, kept well by your real habits. Steps, exercise and sleep come from Apple Health
by themselves; reading, water and family time are a tap (in the app, or straight from the widget). Each
habit feeds one of his four vitals (Energy, Rest, Focus, Spirit), and he shows how you're doing.

He never gets sick and never guilt-trips you: each vital fades a little each day, never reaches zero,
and one good day brings him most of the way back. A full day counts once, however far past the goal you
go, and rest days don't count against him.

## Put it on your iPhone (Xcode, phone plugged in)

You need a Mac with **Xcode** (free, from the App Store) and your Apple developer account.

1. **Once:** install XcodeGen, which makes the Xcode project from `ios/project.yml`:
   ```
   brew install xcodegen
   ```
2. **Once:** tell it your Apple team. Find your Team ID at
   [developer.apple.com/account](https://developer.apple.com/account) › Membership details (10 letters
   and digits), then:
   ```
   echo 'DEVELOPMENT_TEAM = YOURTEAMID' > ios/Config/Local.xcconfig
   ```
   That file stays on your Mac (it's in `.gitignore`).
3. Make the project and open it:
   ```
   cd ios && xcodegen && open FoxBuddy.xcodeproj
   ```
   Run `xcodegen` again after a `git pull` that adds files.
4. Plug in your iPhone, pick it at the top of the Xcode window, and press **Run** (⌘R). The first time:
   - Xcode registers the app's ID, App Group, HealthKit and iCloud (key-value storage, for the backup) for
     you (Signing & Capabilities, "Automatically manage signing"), and the Watch app's IDs too. If it
     complains about iCloud, click the FoxBuddy target › Signing & Capabilities › + Capability › iCloud and
     tick Key-value storage. If it says the bundle ID is taken, change `com.foxbuddy.den` in `project.yml` to
     something of yours, like `com.yourname.foxbuddy`, and run `xcodegen` again.
   - On the iPhone, turn on **Developer Mode** when asked (Settings › Privacy & Security), and trust your
     developer profile (Settings › General › VPN & Device Management).
5. Add the widget: long-press the Home Screen › Edit › Add Widget › Fox Buddy. The medium size has
   tap-to-log buttons; the Lock Screen has small ones too.
6. The Apple Watch app comes with it: once the iPhone app is installed, it appears on a paired Watch (or
   in the Watch app on the iPhone › Available Apps › Install). To run it from Xcode instead, pick the
   **FoxBuddyWatch** scheme and your Watch. Open the iPhone app once so it sends his drawings over; then
   add a complication by touching and holding the watch face › Edit.

## What's where

| | |
|---|---|
| `FoxBuddyKit/` | The logic, shared by the app and the widget: habits, the day-by-day ledger, his vitals and how he looks. Tested with `swift test`. |
| `App/` | The app: the den screen (`DenView`, `DenScene`), a habit's streak page (`HabitDetailView`), the animated fox (`Fox/den-fox.html`, drawing the same files as the desktop fox in `characters/fox`), habits, Apple Health. |
| `App/Assets.xcassets` | The app icon and his den things at four levels (`den-bowl-0` … `den-desk-3`), drawn by `tools/make_den_art.py`. |
| `Widget/` | The Home Screen and Lock Screen widget, and the button that logs a habit from it. |
| `Watch/`, `WatchWidget/` | The Apple Watch app and its complications. They show today's den as the iPhone sends it (`WatchDen`) and send taps back (`WatchTap`). |
| `Shared/WatchLink.swift` | The iPhone and the Watch talking (WatchConnectivity, direct, no server). |
| `App/CloudBackup.swift` | The sealed iCloud copy of the den (`DenBackup` in the kit does the sealing and the merging). |
| `project.yml` | The Xcode project's definition (XcodeGen). |

The den lives in one small file, `den.json`, in the app's App Group, so the app and the widget share it.
A sealed copy goes to your own iCloud (key-value storage), locked with a key kept in iCloud Keychain.
Apple Health is only read, on the iPhone, and only "how much of each habit, each day" is kept.

To see the den with made-up data in a simulator (nothing is saved), add `-demoDen` under Product › Scheme ›
Edit Scheme › Run › Arguments (the Watch scheme takes it too). CI does the same and keeps screenshots on the
run's page (den-screenshots).

## Coming next

- Better fox animation for the app (before charging for it): the same intentionally imperfect drawings,
  with smoother, more natural motion (easing, overlap and follow-through instead of short snapped loops),
  longer idles that don't visibly repeat, and gags that fit what just happened in the den (a habit, a
  find, the time of day, a piece of his room).

- Alerts and a Live Activity from the desktop fox (Claude needs you, Claude's done, a long job running).
- The Mac connection: Focus habits from launch and closing sequences and focus sessions, and his vitals on
  the desktop fox and the Fox Cube.
- The game: acorns, outfits that show on all three screens, weekly quests.

Before the App Store: a privacy policy page (the app collects nothing; Apple still asks for
one), and screenshots.

## Sharing with friends (TestFlight)

Needs the paid Apple Developer Program (the team in `Config/Local.xcconfig` must be that team).

1. **App Store Connect › Apps › + › New App**: iOS, a name (if "Fox Buddy" is taken, try "Fox Buddy Den"),
   bundle ID `com.foxbuddy.den` (Xcode registers it on the first archive if it isn't listed yet), any SKU.
2. **App Information › Privacy Policy URL**: https://foxbuddy.app/privacy.html
   **App Privacy**: one data type is collected, **Usage Data › Product Interaction**, used for
   **Analytics**, **not linked** to the user's identity, **not used for tracking**. (Health data is read on the
   phone and never collected; the Mac link's data is sealed so it isn't collected either.)
3. **Xcode**: destination **Any iOS Device (arm64)**, then **Product › Archive**. In the Organizer:
   **Distribute App › App Store Connect › Upload**, leaving "Manage version and build number" on (it bumps
   the build number each time). Export compliance is already answered in the app (no non-exempt encryption).
4. **App Store Connect › TestFlight**: the build shows up after processing (about 15–30 minutes).
   - **Internal testing** (people on your App Store Connect team, up to 100): add them, no review needed.
   - **External testing** (anyone, up to 10,000): make a group, add the build, fill in Test Information
     (what to test, a feedback email), then add testers by email or turn on a **public link**. The first
     build of a version goes through Beta App Review, usually within a day.
5. Testers install **TestFlight** from the App Store and open the invite. Each gets their own den;
   nothing of yours is shared. Builds last 90 days.


## Anonymous usage numbers (Google Analytics)

The app queues plain events (see `FoxBuddyKit/Analytics.swift` for the list and the rules) and sends them to
the Supabase function `foxbuddy-usage`, which checks each field, drops the IP address and forwards them to GA4
through the Measurement Protocol. Until GA is set up, it accepts events and drops them.

1. In Google Analytics, create a property (or use one), then **Admin › Data streams › Add stream › Web**
   (URL `https://app.foxbuddy.app`). The **Measurement ID** is `G-...`.
2. In that stream: **Measurement Protocol API secrets › Create**. Copy the secret.
3. In Supabase: **Edge Functions › Secrets**, add `GA_MEASUREMENT_ID` and `GA_API_SECRET`.

Events to look for: `app_open` (with `source`), `app_close` (with how long), `page_view` per screen (in Pages
and screens, with `screen_name`; the app's `screen` event arrives as this), `habit_logged` (`where`, `habit`), `good_day`, `piece_drawn`, `ask_reached`, `letter_opened`,
`object_opened`, `fox_tapped`, `game_played`, `tour`, and `daily_state` (how the app is set up). Register the
parameters you want to report on as custom dimensions (Admin › Custom definitions): `source`, `where`, `habit`,
`screen_name`, `game`, `widgets`, `health`, `backup`.
