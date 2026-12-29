# Caspe Inventory

Offline Android app for the feeds store. It handles:
- selling by sack, kilo or piece,
- stock counted in sacks plus open kilos,
- open sacks checked by eye, with weight differences traced back to their sales,
- losses, with a forecast for the next 30 days,
- Excel imports for products, prices, current stock and past profit,
- receipts on a Bluetooth or Wi-Fi printer, plus a PDF receipt,
- profit broken down by category, brand, animal, product, payment (cash or GCash), or sack vs retail.

Everything is stored on the tablet in SQLite. There is no sign-in and no PIN. Online sync is phase 2.

Made for Marc Red M. Caspe. The planning pack is in the `required documents` folder next to this one.

## First run

You need Flutter 3.38 or newer (`flutter --version`) and Android Studio with the Android SDK.

```
cd caspe_inventory
flutter create --org com.caspe --platforms android .
flutter pub get
flutter run
```

`flutter create .` only adds the missing Android project files (Gradle files, icons, launch theme).
It keeps every file that is already here, including:

- `android/app/src/main/AndroidManifest.xml` (Bluetooth and network permissions)
- `android/app/src/main/kotlin/com/caspe/caspe_inventory/MainActivity.kt` and `BluetoothPrinter.kt` (the printer code)

This code was written without a compiler. If `flutter pub get`, `flutter run` or a build shows errors,
copy the whole error text back into the chat and it will be fixed.

## Testing on the laptop (Windows build)

The emulator is slow, so the same app also runs as a Windows program for testing.
Everything works except Bluetooth printing (use the PDF receipt, or a Wi-Fi printer).
The laptop's test data is separate from the tablet's.

```
flutter create --platforms windows .
flutter pub get
flutter run -d windows
```

The first Windows build downloads SQLite and can take a few minutes. After that, press `r` in the
terminal to reload after a code change, or `R` to restart the app. The test data lives in
`%APPDATA%\com.caspe\caspe_inventory`. Delete that folder to start over from the setup screen.

## Printing

No third-party printer plugin is used.

- **Bluetooth:** our own Android code (`BluetoothPrinter.kt`) talks to the printer through Android's
  built-in Bluetooth API over the standard serial profile (SPP). It tries three connection methods,
  sends the receipt in small pieces so cheap printers keep up, and closes the link after each receipt.
- **Wi-Fi or LAN:** the app opens a plain network connection to the printer's IP address, usually port 9100.
  No plugin or native code is involved.
- **Receipt layout:** built by our own code as ESC/POS commands (`lib/data/receipt_service.dart`).

What the app does around printing:
- A sale is always saved before printing starts, so a printer problem never loses a sale.
- Receipts print automatically after each sale. You can turn this off in Settings, Receipt printer.
- Any receipt can be reprinted from Sales, and a reprint is marked REPRINT.
- When a print fails, the app says why in plain words and links to a troubleshooting checklist.
- The PDF receipt works with no printer at all.

**Choosing a printer:** a 58 mm or 80 mm thermal printer that says **ESC/POS** and **Bluetooth (SPP / Classic)**,
or one with a LAN/Wi-Fi port. Bluetooth Low Energy-only printers are not supported. Test the exact model
before the store relies on it.

## Backups

- **Automatic:** the app keeps one copy of the data per day on the tablet: 14 copies while the data is small,
  7 above 50 MB and 3 above 200 MB, so copies never fill the tablet (Settings, Backup and restore). Use it to undo a bad import or a mistake.
- **Off the tablet:** Settings, Backup and restore, Save a backup file. Save it to Google Drive or a USB stick
  at least once a week. Home shows a reminder after 7 days without one. Only this protects the data
  if the tablet breaks or gets lost, until online sync arrives.

- **Before the inventory is deleted**, all data is copied first (the last two of these copies are kept, for 30 days). Restore it from the same list.
- **Restoring** checks the file first. A damaged backup is refused and the current data stays.
- **Updates that change the tables** keep a copy of the old file next to the data, named like `caspe_inventory.db.before-v3`.

## Up to three open sales

The Sell screen holds three sales at once, so a quick customer can be served while another is still choosing.
- Tap a tab to switch. **Add a name**, such as "red shirt", helps charge the right customer.
- An open sale is not a sale yet: stock and profit change only when it is paid.
- Warnings add up all three: 5 kg in one sale and 8 kg in another is too much for a sack with 10 kg.
- Open sales are saved after every change, so they are still there after a brownout. A paid sale is recorded and
  taken off the list in one step, so it cannot come back.
- A sale left open for 30 minutes turns yellow, and Home reminds you to finish it.
- Updates wait until no sale is open.

## Open sacks: how mistakes are caught

Nobody weighs every sack at closing. Instead:

1. **A few looks a day.** The app picks the sacks that sold the most since anyone last looked (3 a day, set in Settings).
   It says how full each should be. "Looks right" is one tap. Only a sack that looks wrong goes on the scale.
2. **A free check when a sack runs out.** Opening a new sack asks about the leftovers: add them to the new sack,
   the old one is empty, or just open a new one. "Just open" never records a loss.
3. **Differences are traced, not written off.** A gap bigger than the normal waste goes to Differences. The app lists
   the kilo sales since the last good check and points at likely causes: a slipped decimal, a double sale, a sale
   nobody rang up, or a sack opened without recording it. It counts as a loss only when someone says it was one.
4. **Fewer mistakes at the counter.** Selling more kilos than are open stops and asks to open a new
   sack, or to weigh the old one if the count is wrong. Saving the same sale twice within 3 minutes asks first.

## Speed after years of use

- Stock and daily profit are kept as running totals, so screens do not add up years of records.
- Tested with a simulated 5 years at 200 sales a day (365,000 sales): about 530 MB of data. On the test machine the
  slowest report took under half a second, and the lists a few milliseconds. A tablet will be slower than that.
- Lists load as you scroll, and Excel files are read in the background.

## The permanent signing key (once, ever)

Android installs an update over the old app only when both are signed with **the same key**. With a different key
the only way forward is uninstalling, which deletes the store's data.

```
.\make_key
```

It asks for a password, makes `android/app/caspe-release.jks` and `android/key.properties`, and puts copies in a
`KEY BACKUP` folder next to this one. Copy that folder to a USB stick **and** Google Drive. Both files are in
`.gitignore`. A release build stops with a message when the key is missing; it never falls back to the debug key.

## Sending a new version to the tablet

```
.\release "What changed, in a few words"
```

This raises the version number, checks the code, runs every test, builds the signed app, asks for a last yes, and
uploads it to a **public** GitHub repo that holds only the finished app (`updateRepo` in `lib/core/update_info.dart`).
It stops before uploading if anything fails, so the tablet keeps the version it has.
Needs GitHub CLI once: `winget install GitHub.cli`, open a new PowerShell window, then `gh auth login`.

On the tablet:
- The app looks for a new version when it opens and every 3 hours. No internet is fine; it tries again later.
- It downloads the file, checks it against its SHA-256 code, and makes a fresh copy of the data.
- On Android 12 and newer it installs by itself while the tablet is unused, never while a sale is open.
  Otherwise Home shows **Update now**. Android asks for permission once.
- Only the app is replaced. Products, sales and stock stay.
- A version cannot be taken back. To undo a bad one, fix the code and release a higher number.

First install: open `https://github.com/<updateRepo>/releases/latest/download/caspe-inventory.apk` on the tablet.
**Never uninstall the app** from the store tablet; that deletes its data.

## Google developer verification (from 2027)

Google is starting to require that apps installed outside the Play Store are registered by their developer.
A free *limited distribution* account in the Android Developer Console covers up to 50 devices. Register the app name
`com.caspe.caspe_inventory` with the SHA-256 fingerprint from `KEY BACKUP/READ ME.txt`, then authorize the tablet.

## Keeping it working for years

- Keep `pubspec.lock` in Git, so every build uses the same plugin versions.
- Do not run `flutter pub upgrade` on a working store build without testing on the tablet and printer first.
- Put this folder in a private GitHub repo.

## How the code is laid out

```
lib/
  main.dart                 opens the database, makes the daily copy, then Setup or the app
  core/theme.dart           burgundy palette, IBM Plex fonts, input style
  core/clues.dart           likely causes of a weight difference
  core/forecast.dart        the loss forecast
  core/format.dart          pesos (stored as centavos), kilos (stored as grams), dates
  data/db.dart              SQLite tables, updates between table versions, backup and restore
  data/backup_service.dart  daily automatic copies and the backup reminder
  data/models.dart          Product, Sale, SaleItem, CartLine, report rows
  data/catalog_repo.dart    categories, brands, products, prices, brand filter
  data/stock_repo.dart      restock and losses
  data/sack_repo.dart       open sacks, checks, the trail, and weight differences
  data/sales_repo.dart      complete, fix and void sales (sales are never deleted)
  data/report_repo.dart     profit summary, profit by group, daily profit, losses, stock value
  data/excel_service.dart   Excel files: products, prices and stock counts
  data/profit_import.dart   past profit from Excel, with a way to remove an import
  data/update_service.dart  finds, checks and installs new versions on the tablet
  data/error_log.dart       problems kept in a text file on the device
  data/receipt_service.dart receipt lines, ESC/POS bytes, PDF
  data/printer.dart         sends receipts by Bluetooth (our Kotlin code) or Wi-Fi (network socket)
  state/open_sale.dart      one open sale
  state/app_state.dart      the three open sales, the store's built-in user, and the refresh signal after every save
  ui/                       screens: home, sell, sales, inventory, reports, settings
android/app/src/main/kotlin/com/caspe/caspe_inventory/
  MainActivity.kt           connects the printer channel and saves backups piece by piece
  BluetoothPrinter.kt       Bluetooth printing with Android's own API
  AppUpdater.kt             installs updates over the app, and waits for the tablet to be idle
tool/                       make_key.ps1 and release.ps1, started by the two .cmd files
```

## Rules the code keeps

- Stock is never typed in. It is the sum of stock movements (restock, sale, open sack, loss, fix, void, stock count, weight difference).
- Medicines can come in boxes and strips. Stock is still counted in pieces: a box of 100 adds 100, and selling a strip of 10 takes 10.
  The cost of the biggest pack is what is kept, so a box that does not divide evenly still costs the right amount.
- Duplicates: a product code is used once, a repeated product name asks first, a GCash reference is accepted once
  (unless its sale was voided), and the same delivery within 10 minutes asks first. A restock or loss can be undone once.
- Sack or Piece can change until the first sale or loss. After that, "Replace this product" makes a corrected one.
- Each sale line keeps its own price, cost, category, brand and animal, so past profit stays right after edits.
- A fixed sale keeps its first version. A voided sale stays in the list but is not counted.
- Settings, Delete inventory removes every product and its stock; Clear all sales removes every sale, receipt and its profit.
  Both ask twice (hold 3 seconds, then type `delete-inventory` or `delete-sales`), are refused while a sale is open,
  copy all data first, and then shrink the data file (`VACUUM`).
- Whole sacks and pieces can be sold below zero as a reservation. A sack can only be opened when one is in stock.
- Errors are pop-ups that stay until X (`showProblem`). Successes show at the top for 2 seconds (`toast`), or 5 with Undo.
- There is no sign-in. Anyone holding the tablet can sell, fix or void sales, change prices, see profit and delete the inventory.
  Every fix and void is still kept in the sale's history with its reason.
- Receipts say "This is not an official receipt." The store keeps issuing its BIR-registered invoices.

## Tests

```
flutter test
```

`store_test.dart` runs the real sales, sack, difference and backup code against a real database.
`open_sales_test.dart` covers the three open sales, including a restart in the middle.
`duplicates_test.dart` covers repeated names, payments, deliveries and undo, and changing Sack to Piece.
`packs_test.dart` covers boxes, strips and pieces.
`delete_inventory_test.dart` covers deleting the inventory and its two checks.
`clues_test.dart` covers the clue finder, the forecast and Excel dates. Run them before every release.
