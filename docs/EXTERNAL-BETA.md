# From build 0.3 (2) to a public TestFlight link

This is the checklist for what is left, in order. It continues step 6 of `docs/TESTFLIGHT.md`.
The drafts below are ready to paste. Change anything you like.

**Who does what:** Claude does step 1 when you say so. Steps 2 to 7 are yours, in App Store
Connect and on the Apple TV. Step 8 is Claude's again, after you send it the link.

---

## 1. Upload build 0.3 (2) (Claude, after your OK)

Build 2 is the first build with **Try the Demo**. Build 1 doesn't have it, so **don't send
build 1 to external testers**: Apple's reviewer would see only a server-address screen and
reject it.

Two things wait on your OK:
- uploading the archive to App Store Connect. It's already built and checked.
- pushing commit f348e72, the demo, to GitHub.

Say "yes" and Claude does both.

## 2. Wait for processing

- About 5 to 30 minutes after the upload, Apple emails you that the build "has completed
  processing".
- In App Store Connect › Mythwatch › TestFlight › tvOS Builds, **0.3 (2)** then shows
  **Ready to Submit**. The encryption question won't come up, because the app already answers
  it.

## 3. Try the demo yourself first (5 minutes)

1. If your internal group ("Owner") doesn't get new builds automatically, open it and add
   build 0.3 (2).
2. On the Apple TV, open the TestFlight app and update Mythwatch.
3. Your real backend is already saved, so the app opens on your recordings. Check that
   tonight's recordings still play.
4. To see the demo the way the reviewer will:
   1. Go to Settings and clear the backend address. That takes you to the first screen.
   2. Choose **Try the Demo**, play **The Long Voyage**, and watch it skip a commercial.
   3. Go to Settings › **Leave the Demo**.
   4. Type your server address back in.

If anything looks wrong, stop here and tell Claude.

## 4. Fill in Test Information (once only)

Go to App Store Connect › Mythwatch › TestFlight. In the sidebar, under **Additional
Information**, open **Test Information**.

**Beta App Description**

> Mythwatch is an Apple TV app for watching the recordings on your own MythTV server, the free,
> open-source DVR you run at home. It lists your recordings by show and season, picks up where
> you left off, and skips the commercials MythTV has marked. You need a MythTV server (version
> 35 or 36) on your home network. No server? Choose Try the Demo on the first screen to look
> around with sample recordings.

**Feedback Email:** an address you don't mind testers seeing.

**Marketing URL:** leave it blank, or use https://github.com/DaleEMartin/mythwatch

**Privacy Policy URL:** https://github.com/DaleEMartin/mythwatch/blob/main/PRIVACY.md

**Beta App Review Information**
- **Contact:** your name, phone and email. Only Apple sees these.
- **Sign-in required:** off. There's no account.
- **Review Notes:**

> Mythwatch is a client for MythTV, a free, open-source DVR server that people run on their own
> home network. The app only plays recordings from the user's own server. It has no accounts,
> no sign-in and no content of its own.
>
> You won't have a MythTV server, so the app has a built-in demo:
>
> 1. Launch Mythwatch. The first screen asks for a server address.
> 2. Choose "Try the Demo".
> 3. Browse the sample recordings and play any of them. Each one plays the same 90-second clip
>    of Big Buck Bunny (© Blender Foundation, CC BY 3.0). "The Long Voyage", under Continue
>    Watching, resumes inside a marked commercial break, so you can see the app skip it.
> 4. Settings › Leave the Demo returns to the first screen.
>
> The demo is built into the app and makes no network connections. The app collects no data.

Click **Save**.

## 5. Make the external group and submit build 2

1. In the sidebar, under **External Testing**, click **+**, name the group **Testers**, and
   create it.
2. In the group, open **Builds**, click **+** and choose **0.3 (2)**.
3. When it asks **What to Test**, paste:

   > First public beta. Connect to your MythTV server, or use Try the Demo, and watch a few
   > recordings. Please report anything that won't play, a resume position that's wrong,
   > commercial skips in the wrong place, and anything confusing. Use Send Feedback in
   > TestFlight, or file an issue at https://github.com/DaleEMartin/mythwatch/issues

4. Click **Submit for Review**. The build shows **Waiting for Review**.

## 6. Wait for beta review

- It usually takes 24 to 48 hours, and it can be longer over the holidays. Apple emails you the
  result.
- **If it's rejected,** paste Apple's whole message to Claude. Common fixes are a clearer
  review note or a small change to the app, followed by a new build (0.3 (3)).

## 7. Turn on the public link

Once the build shows **Approved** (or **Ready to Test**):

1. Open the **Testers** group and click **Enable Public Link**. You can choose
   **Set Tester Limit**, for example 100, so it can't run away.
2. Copy the link. It looks like `https://testflight.apple.com/join/XXXXXXXX`.
3. Optional: open it on your phone to check it works.

## 8. README line (Claude, after your OK)

Send Claude the link. Claude adds a short **Try the beta** section to `README.md`:
- the link;
- what you need (an Apple TV, the TestFlight app and a MythTV server, or the demo);
- where to report problems.

Claude shows you the change, and pushes it only after you say so.

---

## The iPhone and iPad app

The iPhone app has the same bundle id as the Apple TV app (`com.daleemartin.Mythwatch`), so it
goes into the same App Store Connect record as a second platform. Testers then get one Mythwatch
in TestFlight, on whichever devices they have. Its first build goes through beta review too.

1. **Add the iOS platform (you, once).** In App Store Connect › Apps › Mythwatch, click
   **Add Platform** (next to the platform names at the top left, or under the "+" by "tvOS App")
   and choose **iOS**. Nothing else needs filling in for TestFlight. An upload made before this
   step is refused.
2. **Upload (Claude, after your OK).** The archive of 0.3 (3) for iPhone and iPad is built and
   checked. It runs on iPad too; the UI tests pass on an iPad simulator, but it hasn't been
   tried on a real iPad.
3. **Wait for processing.** It's the same as for the Apple TV, but look under **iOS Builds**.
4. **Try it on your iPhone (optional).** Add 0.3 (3) to your internal group, then install it
   from TestFlight on the phone.
5. **Check Test Information.** It's shared between platforms, but open it under iOS and check
   the description and review notes are still there. The review notes say "Siri Remote" nowhere,
   so they suit both.
6. **Submit.** Open the **Testers** group, add build 0.3 (3) under Builds, paste the same
   **What to Test** text, and click **Submit for Review**.
7. **After approval:** the public link doesn't change. People who open it on an iPhone or iPad
   get the iPhone app. Tell Claude, and it will change the README's last line ("The iPhone and
   iPad version isn't on TestFlight yet").

## Afterwards: new builds

- **Builds of 0.3** (3, 4 …): Claude uploads each one when you say so. You add it to the
  Testers group, and it usually goes out without another review. Testers get an update
  notice in TestFlight.
- **A new version** (0.4): the first build goes through beta review again (steps 5 and 6),
  but the Test Information stays filled in.
- **Each build expires** 90 days after upload. Testers need a newer build before then.
