# ParkIT

ParkIT is free to use. Choose a profile, record a vehicle, and keep that parking area's data separate. No activation code, subscription to the app, or online account is required.

[Download ParkIT for Android](https://markcelesteria.github.io/Parking-app/) · [All releases and Windows tester](https://github.com/MarkCelesteria/Parking-app/releases/latest)

Use **Download for Android** on the phone where you will install ParkIT. When the browser reports a supported processor, the page offers a smaller APK. Otherwise it offers the universal version. Both include offline plate recognition and the same features. If you download on a laptop for a phone, choose **Universal**.

## Record your first vehicle

1. Open **Host**, choose **New profile**, give it a name and tap **Save**. Leave **Vehicle log only** on to keep things simple.
2. Tap your profile's name. Check the name at the top of the screen.
3. On Android, switch on **Camera** and center one plate in the box. You can also type a plate and tap **Save**.
4. If the plate needs fixing, tap the plate and then the incorrect character. Choose the right letter or number, or type the complete plate.
5. Choose **Car** or **Motorcycle** if you need to correct the vehicle type. Open **View all data** to search.

The vehicle log keeps one record per plate per day. Hourly parking is available in payment mode. Existing profiles retain their previous settings.

## Try it on a Windows laptop

Extract the entire Windows ZIP. Open **ParkIT.exe**, choose **Host**, and create or select a profile. Select **Practice scanning** to test sample readings or a local plate photo. Practice entries disappear when you leave that screen. Typing into the main profile screen saves a real record on the laptop.

Windows photo recognition uses the installed Windows OCR language and Windows PowerShell. Android uses ML Kit for live camera frames. Phone camera, nearby sync, device authentication, speech and Bluetooth printing require Android. The portable Windows build is for testing. It does not include the native printing plugin.

## Optional features

Open the gear on the first screen. Use the magnifying glass to find a setting.

* Leave **Screen size** on **Auto** to fit the current window, including after rotation. You can also pick a percentage. The app keeps your previous choice.
* Choose English or Filipino, change the theme, or use **Outdoor mode** for higher contrast. Pick a favorite profile to add a shortcut on the first screen.
* Turn on **Guided setup for new profiles** if you want help choosing between **Basic**, **Parking business**, **Multiple attendants** and **Custom**. This leaves existing profiles alone.
* Open **Storage** to check how much space each profile and its photos use. Backups and exports are separate.

On Android, you can require the phone's screen lock for management actions and enable a daily backup on first launch. Anyone who can authenticate with the phone can use owner controls. The attendant name is a label for the activity log.

Use the pencil beside a profile, expand **Optional features**, and save your choices.

* Under **Scanner**, try **Easy mode** for a vehicle log that shows the latest vehicle with a link to the full list. **Duplicate warning** shows the previous time. **Quick undo** gives the Host up to 30 seconds to undo a new, unchanged visit before payment. It is unavailable when sharing or assigning parking spaces.
* On Android, **Practice scanning** lets you try a plate inside the profile without saving a visit. **Camera guidance** gives tips on light and movement. **Adaptive scanning** adjusts image processing when scans slow down or the phone gets warm.
* **Compare with camera image** shows a temporary crop during review. **Remember corrections** stores suggestions in that profile and asks before using them. Enable **Keep a photo of the plate** separately to save images, and **Smaller saved photos** to compress new ones.
* **Scanner** offers enhanced contrast and resolution, two-line plate reading, confirmation on every scan, zoom, light and voice feedback. Enable **Continuous scanning** to keep the camera awake between vehicles. Check important plates visually, particularly 1/7 and M/N/H/W.
* Under **Scanner**, turn on **Show reading agreement** to see how many frames agree and how long the last decision took. For example, `last 780ms` means 0.78 seconds from the first readable frame to a result or a request to check the plate. Opening the camera, aiming, reviewing a choice and saving the record take additional time.
* To save battery, leave **Continuous scanning** off. The camera sleeps after about 30 seconds of inactivity. Tap the preview to wake it. In either mode, ParkIT checks less often when the lane is empty or a recorded vehicle stays in view, and releases the camera when you leave the app.
* **Join settings** controls helper approvals, number of active phones, changes to payments, edits, deletion, list visibility and automatic sync. Update both phones. Sync pending work before changing a policy. A helper can retain previously shared records while disconnected. Hiding a list does not erase cached data. End sync on the helper to remove its copy.
* Under **Join settings**, **Show connection status** shows connections and pending records. **Incremental daily sync** lets phones resume from the last confirmed sync across days. Leave it off to keep the full daily exchange.
* **Parking spaces** adds a Host map, reservations, overstay indicators and entry or exit handling. Enter sections such as `A:20, B:12, Motor:8`. Space assignments are local to one Host.
* Turn off **Vehicle log only** to configure rates. **Checkout and receipts** adds payment methods, discounts, change, QR display, receipts, and cash shifts. Verify transfers in your payment app. A receipt records a transaction and does not process it.
* **Reports and history** adds a dashboard, CSV and Excel downloads, renewal reminders and an activity log. Open **Tools** in the profile to use enabled features.

Shift counts cover cash recorded through that Host's checkout. Count helper collections, extra sales and separate payments independently. Refund entries adjust the checkout ledger. Original visit totals stay in gross reports.

## Backups and updates

Before updating, open **Host** and tap the backup icon. Store the file somewhere private. Install the new APK over the existing version and keep the old app installed until the backup is safe. A backup can contain plates, financial records and any optional plate images. Keep exported reports and older backups private.

If you have 2.0 or earlier, install 2.1 or later manually once. Keep the original app installed. When you open ParkIT, it checks GitHub for a stable release up to once a day. Offline use continues if GitHub is unavailable. The request includes no parking records. GitHub receives normal connection information, including your IP address.

* Tap the gear on the opening screen, then **Check for updates**. Check manually at any time or switch off **Automatic update checks**.
* When a new version is available, review its notes and size, then tap **Download**. ParkIT checks the file size and SHA-256 digest. Android also checks the package name, version and signing certificate before opening the system installer.
* From 2.1.1 onward, ParkIT chooses a smaller update for your phone when available and clears its private installer cache after installation. Files you download yourself in a browser stay in your Downloads folder.
* Android may ask you to allow ParkIT as an installation source. Return to ParkIT and tap **Install update**, then confirm in Android. Keep Play Protect enabled. Stop if your device identifies a harmful app.
* On Windows, choose **Show new version** once the download finishes. Close the old copy and use the new ParkIT.exe in the new Downloads folder. Your profiles are stored separately in your Windows user account.

## Build and test

Use Flutter 3.47.6 with Dart 3.13.5 or a compatible installation. Run `flutter pub get` and `flutter test`. Use `flutter run -d windows` with the Visual Studio C++ desktop workload, or run `build-laptop.ps1` with a 64-bit MinGW compiler for the portable tester.

For Android, configure the local signing key in `android/key.properties` or point the `PARKIT_KEY_PROPERTIES` environment variable to an external properties file. Keep signing files private. Run `build.ps1` for the release APK.

## Publish a release

1. Increase the version name in both `pubspec.yaml` and `lib/update_feed.dart`, increment the Android build number and run the tests. Build both packages using the original Android signing key.
2. Create a draft GitHub release tagged `vX.Y.Z`. Include the universal `ParkIT-X.Y.Z.apk` for older updaters, the three smaller `ParkIT-X.Y.Z-<abi>.apk` packages (`arm64-v8a`, `armeabi-v7a`, `x86_64`) and `ParkIT-Windows.zip`. Verify all GitHub SHA-256 digests and the same Android version code across APKs before publishing as the latest stable release.
3. [GitHub Actions](https://github.com/MarkCelesteria/Parking-app/actions/workflows/pages.yml) publishes the Android site after checking each APK digest and signing certificate. It also runs for site changes on main or a manual dispatch. Only generated files in `build/pages` are deployed. The Windows tester remains on GitHub Releases.
