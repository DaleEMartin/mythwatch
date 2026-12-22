# Getting Mythwatch onto TestFlight: the owner's part

Written 2026-12-20 for the first upload of the Apple TV app (version 0.3, build 1). These are
the steps that use your Apple account. Claude's preparation is listed at the end. Nothing here
had been done when this was written.

The order:

1. Check your developer account (5 minutes)
2. Create the distribution certificate (2 minutes)
3. Create the app record in App Store Connect (10 minutes)
4. Upload the build (Claude runs it with you there, or you use Xcode; 10 minutes plus Apple's processing)
5. Test it yourself as an internal tester (10 minutes)
6. Open it to external testers (needs the demo mode and a privacy policy first; then 1–2 days of Apple review)

Steps 1–5 need no Apple review, so you can be running a TestFlight build on your own Apple TV
while the external-testing pieces are still being built.


## 1. Check your developer account

Go to https://developer.apple.com/account and sign in.

- **Membership.** It should say "Apple Developer Program" with an expiry date in the future.
  TestFlight needs the paid membership ($99 a year). The development certificate on this Mac
  doesn't prove you have it, because free accounts get those too.
- **Team ID.** It should be `D637HR5735`, the team the Xcode project signs with. If you belong
  to more than one team, use that one throughout.
- **Agreements.** If a banner asks you to accept an updated Program License Agreement, accept
  it. Uploads fail until you do. A free app doesn't need the "Paid Apps" agreement or banking
  details.


## 2. Create the distribution certificate

This Mac has only an "Apple Development" certificate. App Store and TestFlight builds are signed
with an "Apple Distribution" certificate.

1. In Xcode, open **Settings** (Cmd-,) and choose **Accounts**.
2. Select your Apple Account on the left, then team D637HR5735 on the right.
3. Click **Manage Certificates…**
4. Click **+** at the bottom left and choose **Apple Distribution**.
5. Click **Done**.

This puts the certificate and its private key in your login keychain. If you later upload from
another Mac, export it from here first (right-click it in Manage Certificates, then "Export
Certificate").

You can skip this step. Xcode will offer to make the certificate during step 4. Doing it now
just means one less dialog then.


## 3. Create the app record in App Store Connect

Go to https://appstoreconnect.apple.com and choose **Apps**.

1. Click the blue **+** and choose **New App**.
2. Fill in the form:
   - **Platforms:** tick **tvOS**. You can tick iOS as well now, or add it later. The iPhone
     app uses the same bundle ID, so both go in this one record (that's "universal purchase":
     one listing, both devices).
   - **Name:** `Mythwatch`. Names are unique across the whole store, up to 30 characters. If
     it's taken, try "Mythwatch for MythTV" or "Mythwatch DVR". This is only the store name.
     The name under the icon on the Apple TV stays "Mythwatch" either way.
   - **Primary language:** English (U.S.).
   - **Bundle ID:** choose `com.daleemartin.Mythwatch` from the menu. Xcode's automatic
     signing should already have registered it. If it's missing, open
     developer.apple.com › Certificates, Identifiers & Profiles › Identifiers, click +,
     choose "App IDs", type "App", Description "Mythwatch", and set Bundle ID "Explicit" to
     `com.daleemartin.Mythwatch`. Then reload the New App form.
   - **SKU:** any private label you like, for example `MYTHWATCH-1`. Nobody else sees it, and
     it can't be changed later.
   - **User Access:** Full Access.
3. Click **Create**.

You don't need to fill in the App Store listing (screenshots, description, pricing) for
TestFlight. That's only for a store release.


## 4. Upload the build

Before this step Claude will have set the version to 0.3 (build 1), added the export-compliance
key and the privacy manifest, and committed them (see the end).

You can do the upload either way.

**Option A: Claude runs it with you present.** Claude archives the Release build, exports it
for App Store Connect, and uploads it with `xcodebuild`. Xcode uses your signed-in account, so
you don't need to type anything unless macOS asks for keychain access to the new certificate.
If it does, click "Always Allow". You'll see the build appear in App Store Connect.

**Option B: you do it in Xcode.**
1. Open `Mythwatch/Mythwatch.xcodeproj`.
2. In the toolbar, choose the **Mythwatch** scheme (not MythwatchPhone) and the destination
   **Any tvOS Device (arm64)**.
3. Choose **Product › Archive**. It takes a couple of minutes. The Organizer window opens when
   it's done.
4. Select the new archive and click **Distribute App**.
5. Choose **App Store Connect**, then **Distribute**. Don't choose "TestFlight Internal Only",
   because a build uploaded that way can never go to external testers.
6. Leave automatic signing on. Xcode makes the distribution profile and uploads the build.

**Either way, afterwards:**
- Apple processes the build, usually in 10–30 minutes. You get an email saying it's ready.
  Until then it shows as "Processing" under the TestFlight tab.
- If the email asks about **export compliance**, the Info.plist key didn't take. Answer
  "None of the algorithms mentioned above" (Mythwatch uses only Apple's own HTTPS) and tell
  Claude.
- If Apple sends an email about missing privacy reasons or an invalid binary, forward it or
  paste it to Claude. Apple's messages say exactly which key or file is wrong.

Every later upload needs a higher build number (0.3 build 2, build 3 …). Claude will bump it
before each upload.

**The version rule.** `MARKETING_VERSION` (0.3) is the same in every target and matches the git
tag for that release. `CURRENT_PROJECT_VERSION` (the build number) goes up by one with every
upload to App Store Connect, from either app, and never resets, even when the version changes.
Raise it in the project file, commit it, and then archive.


## 5. Test it yourself as an internal tester

Internal testers are people with a role on your App Store Connect account. You're the Account
Holder, so you count. Internal builds need no Apple review.

In App Store Connect, open Mythwatch and click the **TestFlight** tab.
1. In the sidebar under **Internal Testing**, click **+** to make a group. Call it "Owner".
2. Add yourself to the group.
3. Turn on **Automatic Distribution** so each new build reaches you without extra clicks.
4. Add build 0.3 (1) to the group if it isn't there already.

On the Apple TV:
1. Open the **App Store**, search for **TestFlight**, and install it (it's Apple's app, free).
2. Open TestFlight. It uses the Apple Account signed into the Apple TV's App Store, so that
   account must be the one in your "Owner" group. If the Apple TV uses a different account
   (a family member's, say), add that address to the group instead.
3. Mythwatch shows up in TestFlight. Choose **Install**. It replaces the Debug build Claude
   installed, and you may have to enter your MythTV backend again because the settings can
   start fresh.
4. Check it the way you checked the Debug build: Test Connection, browse recordings, play one,
   resume, skip a commercial break.

TestFlight builds stop working 90 days after upload. Upload a new build before then.


## 6. Open it to external testers

External testers are anyone you invite by email or with a public link (up to 10,000). The first
build of each version goes through Apple's **beta app review**. That's lighter than full App
Store review but still a real check: a reviewer installs the app and has to be able to see it
work.

**Two things must exist before you submit. Both are Claude's work, but you need to OK them:**

- **A demo mode.** Apple's reviewer has no MythTV backend, so today they would see an empty
  app asking for a server address, and reject it as "can't be reviewed" (guideline 2.1). The
  usual fix is a "Try the demo" button on the first screen. It would show a few invented
  recordings, made up like the test fixtures, and play a short freely licensed clip such as
  Big Buck Bunny (Creative Commons). That's a new feature and needs a spec change, so it's
  its own task. Don't give Apple the address of your real backend. It would mean opening
  your DVR to the internet.
- **A privacy policy URL.** Apple requires one for external testing. Mythwatch collects
  nothing and talks only to the backend you point it at, so the policy is a few sentences.
  Claude can draft `PRIVACY.md` in the repository, and its GitHub link can serve as the URL.
  A GitHub Pages page would look tidier but isn't needed.

**Then, in App Store Connect › Mythwatch › TestFlight:**
1. Open **Test Information** (in the sidebar under "Additional Information") and fill in:
   - **Beta App Description:** what Mythwatch is, two or three sentences. Claude can draft it.
   - **Feedback Email:** where testers' feedback goes. Use an address you're happy for testers
     to see.
   - **Privacy Policy URL:** the link from above.
   - **Beta App Review Information:** your name, phone and email (only Apple sees these).
     Leave "Sign-in required" off. In **Review Notes**, explain that Mythwatch is a client for
     MythTV, a home DVR server, and that the reviewer can use "Try the demo" without one.
     Claude can draft the notes.
2. Under **External Testing**, click **+** to make a group, for example "Testers".
3. Add build 0.3 (1) to the group. App Store Connect asks you to **Submit for Review**. Do it.
4. Review usually takes 24–48 hours. You get an email with the result. If it's rejected, paste
   the message to Claude.
5. When it's approved, add testers by email or turn on a **public link** and share that. Each
   tester installs TestFlight on their Apple TV and accepts the invitation.

Later builds of the same version (0.3 build 2, 3 …) usually go to external testers without
another full review. A new version (0.4) gets reviewed again.


## What Claude prepares first (no Apple account needed)

- Version 0.3, build 1, in the Xcode project, and the rule for raising the build number
  written into the docs.
- `ITSAppUsesNonExemptEncryption = NO` in Info.plist, so Apple doesn't ask about encryption on
  every build.
- `PrivacyInfo.xcprivacy` declaring that Mythwatch collects no data and naming the reasons for
  the system APIs it uses (UserDefaults for settings). Claude will also check VLCKit for APIs
  that need a reason.
- Optional: shrink the 6.5 MB icon images, and reproduce the BSD/MIT/zlib notice texts.
- For external testing: the demo mode, `PRIVACY.md`, and drafts of the beta description and
  review notes.

## Licences (your answer to question 2)

Mythwatch's own code is already MIT (`LICENSE`), so nothing changes there.

The insulation you remember is real, but it's in the code, not the licence. VLCKit is used in
one file, `VLCPlayerEngine.swift`, behind the `PlayerEngine` protocol, so it could be swapped
for another player without touching the rest of the app. The app you ship still contains the
VLCKit framework, though, so the LGPL covers that one framework inside it. Your code stays MIT.

For that framework the app already does what the LGPL asks: VLCKit is a separate dynamic
framework, its licence and notices are in Settings › About › Licences and in
`THIRD_PARTY_NOTICES.md`, and the notices say where to get its source. "Ship it and see if
anyone complains" is how VLC and many other App Store apps handle it.
