# ParkIT

ParkIT is free to use. Choose a profile, record a vehicle, and keep that parking area's data separate. No activation code, subscription to the app, or online account is required.

[Download ParkIT](https://github.com/MarkCelesteria/Parking-app/releases/latest)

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

Open the gear on the first screen to change display size, theme, and English or Filipino labels for the main controls. On Android, you can require the phone's screen lock for management actions and enable a daily backup on first launch. Anyone who can authenticate with the phone can use owner controls. The attendant name is a label for the activity log.

Use the pencil beside a profile, expand **Optional features**, and save your choices.

* **Scanner** offers enhanced contrast and resolution, two-line plate reading, confirmation on every scan, zoom, light, continuous scanning and voice feedback. The agreement count measures recent frames. Check important plates visually, particularly 1/7 and M/N/H/W.
* **Join settings** controls helper approvals, number of active phones, changes to payments, edits, deletion, list visibility and automatic sync. Update both phones. Sync pending work before changing a policy. A helper can retain previously shared records while disconnected. Hiding a list does not erase cached data. End sync on the helper to remove its copy.
* **Parking spaces** adds a Host map, reservations, overstay indicators and entry or exit handling. Enter sections such as `A:20, B:12, Motor:8`. Space assignments are local to one Host.
* Turn off **Vehicle log only** to configure rates. **Checkout and receipts** adds payment methods, discounts, change, QR display, receipts, and cash shifts. Verify transfers in your payment app. A receipt records a transaction and does not process it.
* **Reports and history** adds a dashboard, CSV and Excel downloads, renewal reminders and an activity log. Open **Tools** in the profile to use enabled features.

Shift counts cover cash recorded through that Host's checkout. Count helper collections, extra sales and separate payments independently. Refund entries adjust the checkout ledger. Original visit totals stay in gross reports.

## Backups and updates

Before updating, open **Host** and tap the backup icon. Store the file somewhere private. Install the new APK over the existing version and keep the old app installed until the backup is safe. A backup can contain plates, financial records and any optional plate images. Keep exported reports and older backups private.

## Build and test

Use Flutter 3.47.6 with Dart 3.13.5 or a compatible installation. Run `flutter pub get` and `flutter test`. Use `flutter run -d windows` with the Visual Studio C++ desktop workload, or run `build-laptop.ps1` with a 64-bit MinGW compiler for the portable tester.

For Android, configure the local signing key in `android/key.properties` or point the `PARKIT_KEY_PROPERTIES` environment variable to an external properties file. Keep signing files private. Run `build.ps1` for the release APK.
