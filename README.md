<div align="center">
  <img src="assets/kesedar-icon.png" width="112" height="112" alt="Kesedar app icon">
  <h1>Kesedar</h1>
  <p><strong>Personal finance for iPhone, without a bank connection</strong></p>
  <p>Track spending, credit card statements, installments, budgets, and savings goals in one place.</p>
  <p><strong>SwiftUI · WidgetKit · Apple Vision</strong></p>
  <p><a href="#app-preview">App preview</a> · <a href="#product-decisions">Product decisions</a> · <a href="#validation-and-status">Project status</a> · <a href="#build-the-source">Build the source</a> · <a href="#türkçe">Türkçe</a></p>
</div>

## App preview

| Home | Wallet |
| :---: | :---: |
| <a href="assets/home.png"><img src="assets/home.png" width="340" alt="Home dashboard with spending summary and financial widgets"></a> | <a href="assets/wallet.png"><img src="assets/wallet.png" width="340" alt="Wallet showing available credit and the statement timeline"></a> |
| Review spending, budgets, and savings at a glance. | Track balances, available credit, and statement dates. |

| Spending analysis | New expense |
| :---: | :---: |
| <a href="assets/analysis.png"><img src="assets/analysis.png" width="340" alt="Spending chart and monthly totals"></a> | <a href="assets/new-expense.png"><img src="assets/new-expense.png" width="340" alt="Expense entry with amount keypad, category, and date"></a> |
| Compare recorded and planned spending. | Log a purchase manually or import it from an image. |

<sub>iPhone simulator captures with sample data. Select an image to open it at full size.</sub>

## Product decisions

| Scenario | How Kesedar handles it |
| --- | --- |
| A card closes mid-month | Credit card activity follows the card’s statement cycle. Monthly budgets follow the calendar month. |
| A bank account funds a credit card payment | The payment tracks both the funding account and the card, keeping the original purchase from being counted twice. |
| A user compares spending early in the month | The widget compares the same number of elapsed days in each period. |
| A receipt or bank screenshot is imported | Apple Vision reads the image on the device. The user reviews the suggested amount and category before saving. |

Photo import supports Turkish text even with the interface set to English. Declined payments are excluded from expense suggestions. When the user saves only some suggestions, the remaining ones stay available for review.

## Technology

| Technology | Role |
| --- | --- |
| SwiftUI | Native iPhone interface for transaction entry, wallet, budgets, and analysis |
| WidgetKit | Home Screen summaries and spending comparisons |
| Apple Vision | On-device text recognition for receipts and bank screenshots |

The app works offline, supports tracking in multiple currencies, and offers data export and password-encrypted backups.

## Validation and status

**Kesedar is in development.** This repository documents the project’s design and implementation decisions as a portfolio case study.

Validation uses sample financial records to check statement boundaries, available-credit calculations, installment schedules, and photo import. Clean-install and large-text scenarios have been exercised in the iPhone simulator. Backup restoration on a physical iPhone is still being validated.

Browse the standalone [SwiftUI source snapshot](source/). The public build uses a separate bundle identity and demo data.

## Build the source

Open [`source/NativeWidgetProject/Kesedar.xcodeproj`](source/NativeWidgetProject/Kesedar.xcodeproj) in Xcode and select an iOS simulator. To compile the app and widget without signing from the repository root:

```sh
xcodebuild -project source/NativeWidgetProject/Kesedar.xcodeproj \
  -scheme Kesedar -configuration Release -sdk iphonesimulator \
  -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
```

The public snapshot was built against the iOS 27.2 simulator SDK. Physical-device signing and Keychain sharing require your own development configuration. The repository does not include an open-source license for the app code; the included fonts retain their separate license notices.


## Türkçe

Kesedar, banka bağlantısı gerektirmeden harcamaları, kredi kartı ekstrelerini, taksitleri, bütçeleri ve birikim hedeflerini takip etmek için geliştirdiğim bir iPhone uygulaması. Fiş ve banka ekran görüntülerini cihazda okur. Önerilen tutar ve kategoriyi kaydetmeden önce kullanıcıya gösterir.
