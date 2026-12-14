<div align="center">
  <img src="assets/kesedar-icon.png" width="88" height="88" alt="Kesedar app icon">
  <h1>Kesedar</h1>
  <p><strong>Track everyday spending and know what’s due on each card</strong></p>
  <p>Kesedar brings expenses, card statements, installments, budgets, and savings goals together in an offline-first iPhone app. It works without linking a bank account.</p>
  <p><strong>SwiftUI · WidgetKit · Apple Vision</strong></p>
  <p><a href="#app-preview">App preview</a> · <a href="#a-day-with-kesedar">Daily use</a> · <a href="#from-receipt-to-saved-expense">Photo import</a> · <a href="#privacy-and-security">Privacy &amp; security</a> · <a href="#validation-and-status">Project status</a> · <a href="#build-the-source">Build the source</a> · <a href="#türkçe">Türkçe</a></p>
</div>

## App preview

| Home | Wallet |
| :---: | :---: |
| <a href="assets/home.png"><img src="assets/home.png" width="220" alt="Home dashboard with spending summary and financial widgets"></a> | <a href="assets/wallet.png"><img src="assets/wallet.png" width="220" alt="Wallet showing a sample account balance and activity"></a> |
| Review spending, budgets, and savings at a glance. | Track balances and activity across accounts. |

| Spending analysis | New expense |
| :---: | :---: |
| <a href="assets/analysis.png"><img src="assets/analysis.png" width="220" alt="Spending chart and monthly totals"></a> | <a href="assets/new-expense.png"><img src="assets/new-expense.png" width="220" alt="Expense entry with amount keypad, category, and date"></a> |
| Compare recorded and planned spending. | Log a purchase manually or import it from an image. |

<sub>iPhone simulator captures with sample data. Select an image to open it at full size.</sub>

## A day with Kesedar

| What you want to do | Where to start |
| --- | --- |
| **Log a purchase** | Open New expense, choose the category and payment method, and enter the amount. You can also start from a receipt or bank screenshot. |
| **Check what you owe** | Open Wallet to see cash, bank accounts, and credit cards together. For a card, check the available credit, statement dates, and upcoming installments. |
| **See where your money went** | Open Spending analysis to compare recorded spending with planned expenses, or see how the current period compares with the same number of days in the previous one. |
| **Plan your next month** | Set budgets, track savings goals, and choose the overview widgets you want on Home. |

## From receipt to saved expense

```mermaid
flowchart TD
    Image["Receipt or bank screenshot"] --> OCR["Text recognition on iPhone"]
    OCR --> Detected{"What does the image show?"}
    Detected -->|"Expense candidate"| Review["Review amount and category"]
    Detected -->|"Declined payment"| Skip["Exclude from expenses"]
    Review -->|"Confirm"| Saved["Save expense"]
    Review -->|"Leave for later"| Pending["Keep suggestion for review"]
```

The user confirms the suggested amount and category before anything is saved. Photo import can read Turkish text while the interface is set to English.

## How card and budget dates work

With a statement that closes on the 15th, a purchase on May 20 falls in the next card statement and still counts toward May’s spending budget.

```mermaid
flowchart TD
    Buy["Purchase on May 20"] --> Budget["May spending budget"]
    Buy --> Statement["Statement closing June 15"]
    Statement --> Pay["Pay the card from a bank account"]
    Pay --> Balance["Card debt and bank balance update"]
```

Kesedar tracks the card being paid and the account funding the payment. That keeps the original purchase from being counted twice. Installments can be reviewed alongside upcoming statement activity.

## Technology

| Technology | Role |
| --- | --- |
| SwiftUI | Native iPhone interface for transaction entry, wallet, budgets, and analysis |
| WidgetKit | Home Screen summaries and spending comparisons |
| Apple Vision | On-device text recognition for receipts and bank screenshots |

Kesedar supports tracking in multiple currencies and exporting records.

## Privacy and security

**Your finances stay on your device.** Tracking expenses, reviewing budgets and card statements, and importing receipts work without an internet connection, a Kesedar account, or a bank connection. Kesedar does not automatically sync financial records.

| Protection | How it works |
| --- | --- |
| Encrypted local ledger | CryptoKit encrypts stored financial records with AES-256-GCM. The key stays in the iOS Keychain and is accessible only on this device while it is unlocked. |
| Offline receipt and screenshot recognition | Apple Vision recognizes text on the iPhone. Kesedar suggests the amount and category locally. It sends neither the image nor the extracted text to a cloud AI service. |
| Password-encrypted backups | Backup files use AES-256-GCM. A separate key is derived from your backup password using PBKDF2-HMAC-SHA-256 with a random salt and 600,000 iterations. You choose where to save the file. Excel exports are unencrypted. |
| Optional app lock | iOS authenticates you with Face ID or your device passcode. Kesedar does not receive your biometric data or passcode. |
| Widget privacy | The widget hides amounts by default. If you enable them, it receives a monthly summary and related totals. |

See the [local ledger](source/KesedarNative.swift), [backup encryption](source/NativeBackupCodec.swift), and [on-device photo import](source/NativePhotoImport.swift) in the public source snapshot.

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

Kesedar, günlük harcamaları ve kredi kartı borçlarını banka hesabı bağlamadan takip etmek için geliştirdiğim bir iPhone uygulaması. Cüzdan’da hesaplarını, kullanılabilir kart limitini, ekstre tarihlerini ve taksitlerini görebilirsin. Harcama analiziyle aylık gidişatı inceleyebilir, bütçe ve birikim hedefleri oluşturabilirsin.

Harcama takibi ve fiş okuma internet bağlantısı gerektirmez. Apple Vision, fiş ve banka ekran görüntülerini iPhone’da okur. Tutar ve kategori önerisi cihazda hazırlanır ve sen onaylayınca kaydedilir.

Finans kayıtları AES-256-GCM ile şifrelenir. Anahtar, iPhone’un Anahtar Zinciri’nde cihazına bağlı olarak saklanır. Yedekleri ayrı bir parolayla şifreleyebilir, uygulamayı Face ID veya cihaz parolasıyla kilitleyebilirsin.
