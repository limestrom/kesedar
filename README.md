<img src="assets/kesedar-icon.png" alt="Kesedar app icon" width="96">

# Kesedar

**An offline-first personal finance app for iPhone, built in SwiftUI.**

Kesedar helps people track daily spending, credit-card statements, installments, budgets, and savings goals without connecting a bank account.

| Platform | Approach | Status |
| --- | --- | --- |
| iOS · SwiftUI · WidgetKit | Local-first · Apple Vision OCR | In development |

## Screenshots

Captured in the iPhone simulator with sample data.

| Home | Spending analysis |
| :---: | :---: |
| <img src="assets/home.png" alt="Kesedar home dashboard" width="230"> | <img src="assets/analysis.png" alt="Spending chart and monthly totals" width="230"> |

| Wallet | New expense |
| :---: | :---: |
| <img src="assets/wallet.png" alt="Wallet with available credit and statement timeline" width="230"> | <img src="assets/new-expense.png" alt="New expense sheet with category, date, and keypad" width="230"> |

## What it does

- **Wallet:** View cash, bank accounts, and credit cards together. Card activity follows the statement cycle rather than the calendar month.
- **Spending analysis:** See recorded and planned spending separately. The widget compares equivalent elapsed days across periods.
- **Receipt and screenshot import:** Apple Vision reads text on the device. The user reviews the suggested amount and category before saving. Turkish text can be processed even when the interface is in English.
- **Budgets and savings:** Set goals, track money in multiple currencies, and customize the dashboard.
- **Data portability:** Export records and create password-encrypted backups. Backup restoration on a physical iPhone is still being validated.

## A design decision worth showing

A credit card that closes on the 15th does not behave like a calendar-month budget. Kesedar treats those as different periods. It also separates the **card being paid** from the **account funding the payment**, so a card payment is not counted as a new purchase.

## How photo import works

```text
Receipt or screenshot → On-device OCR → Candidate amount and category
                                         ↓
                                  User reviews and saves
```

A declined payment should not become an expense. When users save only some results, the remaining suggestions stay available for review.

## Quality checks

Development uses synthetic financial data to check statement boundaries, available-limit precision, installment schedules, and the behavior of the photo-review flow. Clean-install and large-text scenarios have been exercised in the simulator. Simulator checks are reported separately from physical-iPhone checks.

## Project status

This repository is a portfolio overview. It does not contain the app’s source code, signing material, or personal finance records.

---

**Türkçe:** Kesedar; harcamaları, kart ekstrelerini, taksitleri, bütçeleri ve birikim hedeflerini tek yerde takip etmek için geliştirdiğim bir iPhone uygulaması. Fiş ve ekran görüntüsü okuma cihazda çalışır; öneriler onay olmadan kaydedilmez.
