# DropLog

DropLog is an offline iPhone delivery log for iOS 17 and later. It starts with no orders, addresses, apartments or gate codes. No account, CSV, webhook or shortcut is required for local use. All OCR uses Vision on the phone.

## Install or update from Windows

1. Open [Build DropLog](https://github.com/droplogapp/droplog-ios/actions/workflows/build-ipa.yml). Download DropLog-unsigned from a successful main run. Extract the outer ZIP once to get DropLog-unsigned.ipa.
2. Connect your unlocked iPhone, trust your computer and open [Sideloadly](https://sideloadly.io/). Select the device and IPA, sign with your Apple Account and click Start. Follow iOS prompts for developer trust and Developer Mode. For SideStore, follow its [installation guide](https://docs.sidestore.io/) and select the IPA from Files in My Apps.
3. This build uses com.droplogapp.droplog. When switching from an earlier bundle ID, keep the previous installation and use Sync / CSV → Backup All (4 CSVs) before switching. Import all four files here and verify the records. Reconfigure shortcuts, notification access and any optional webhook. For future updates use the same signing account and bundle settings.

## Scan a delivery

Use Today → Analyze Screenshot to pick a screenshot. For hands-free use, enable notifications and open Settings → Set up Scan Drop. In Apple Shortcuts add Take Screenshot followed by DropLog’s Scan Drop action. Give the action the screenshot as input. Name the shortcut Scan Drop and assign it under Settings → Action Button → Shortcut or say “Siri, Scan Drop”. Existing personal shortcuts can be renamed in Shortcuts.

1. Scan an offer. Check the active address, items and mileage. Clear it if you skip the delivery.
2. Optionally scan a dropoff to refine the address, add a unit and learn access details. A held dropoff takes priority over the offer. The app tracks one delivery at a time.
3. Scan the payout once. Either the dropoff or the offer supplies the address. DropLog keeps the offer amount and plus sign. Hidden tips are the positive difference between payout and offer, or zero when there is no offer. An unreadable payout preserves the active delivery.

Settings → Offer Metrics controls hourly and per-mile rates in the active offer and notifications. A blank or zero minimum disables the threshold cue. All alerts are silent. Flagged offers and dropoffs request Time Sensitive delivery. Focus settings and the entitlements retained by your signing service determine delivery. The error haptic is limited to in-app analysis.

Verify OCR before relying on access information. A hash on an address line indicates a unit. A numeric hash in instructions can be a gate code. Street codes assume a single local area. Restrict lock-screen previews if needed.

## Correct and back up

Today → Add Order adds a manual order. Use Set goal on the skyline card for a recurring daily target. Today’s payouts update progress automatically. Edit the goal or clear it with zero. Choose All orders to edit or delete older entries. Lookup → + adds an address, apartment or street. Tap a location to edit its details, including flags on the address or unit.

Sync / CSV → Backup All (4 CSVs) opens the share sheet. Save all four files together in a private location. To restore, import addresses, apartments, gate codes and completed orders using the matching buttons. Backup notes preserve address gate overrides and base pay/tips with DropLog markers. Standard order exports omit those markers. Backup files contain sensitive information in plain text. Settings, Keychain tokens and pending scans are excluded.

Offers without a unit show order history for the entire house. Specifying a unit limits history to that unit. Repeated CSV addresses are merged by normalized street number, street and unit. Hash numbers in order notes are not unit labels.

DropLog does not extract customer names. Keep personal details out of manual notes and imported files. Existing notes can contain older text. To start over, review a private backup first and use Sync / CSV → Clear All Local Data. Confirming removes delivery records and pending scans on this device. It does not delete settings, exported files or data already received by another service.

## Optional GitHub CSV pull

In Sync / CSV, enter the repository as owner/repo and the branch (default main). Put the four UTF-8 backup files at the root of that branch. Use a private repository for delivery data. Leave GitHub Token blank for public files. For private access use a fine-grained token scoped to that repository with [Contents read permission](https://docs.github.com/en/rest/repos/contents#get-repository-content). Save it explicitly or enter it before pulling. Tokens are kept in the device Keychain per repository. Remove token switches that repository back to anonymous requests.

Pull CSVs from GitHub imports addresses.csv, apartments.csv, gate_codes.csv and completed_orders.csv using the same merge rules as Files. The timestamped counts include updates. Missing files are skipped. If all four return 404, verify the branch, file names and repository access. This feature makes no scheduled requests and never uploads CSVs.

## Optional AI Webhook

Off by default. Enter an HTTPS endpoint and bearer token in Settings, enable the toggle and tap Test Webhook. The test sends a test event without customer data. The token is stored in the iOS Keychain for that endpoint. Changing the URL or token disables sync until enabled again.

Events are HTTPS JSON POSTs with a bearer authorization header. Each contains event and an ISO 8601 timestamp. Depending on the event, scan, source, order, address, apartment and street contain the relevant data. Event names are screenshot, offer, dropoff, payout, manual_order and address_update. Order deletion uses manual_order with deleted set to true. Sending is best effort, with no retry queue. Offline failures or app suspension can interrupt delivery. Check last sync in Settings. Only enable this for a trusted recipient authorized to receive addresses, gate codes and pay. Free-text notes are excluded from structured records. When enabled, every Scan Drop or picker scan sends the text read on-device, including unrecognized screens and the setup test. Images stay on the device. OCR text may contain personal information. The screenshot event includes in_app, scan_kind and ocr_text. Text is limited to the first 8,000 characters and may be shortened further for JSON size (ocr_truncated). An OCR failure sends empty text with ocr_error. The shortcut waits up to about ten seconds for the screenshot request while local processing continues. Recognized scans also produce their existing structured events. Delivery order is not guaranteed.

## Development

On macOS install XcodeGen, run `xcodegen generate` and open DashSnap.xcodeproj. CI runs simulator tests, verifies the packaged name and identifier, builds the unsigned IPA and captures screenshots. Test fixtures use synthetic data. For an optional shortcut template, run `python3 shortcut.py` on a Mac signed into iCloud and sign the generated file with Apple’s shortcuts tool before including it under DashSnap/. The normal build uses guided setup.
