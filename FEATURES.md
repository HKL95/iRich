# iRich features

The aim is to match two App Store apps first, then add what they lack:

- **iCost** by Guangzhou Quji Technology
- **Money Manager Expense & Budget** by Realbyte, assumed to be the "Money Management" app that was meant

The lists come from each app's App Store page and iCost's help site.

## In iRich

| Feature | iCost | Money Manager |
|---|---|---|
| Expense, income and transfer records | Yes | Yes |
| Calculator keypad | Not listed | Yes |
| Categories and subcategories with icons, colours, sorting, archiving and merging | Yes | Yes |
| Accounts with groups, hiding, archiving and credit limits | Yes | Yes |
| Transfers that keep both account balances right, with fees and discounts | Yes | Yes |
| Credit card statement day, due day and amount to pay | Yes | Yes |
| Match an account to its real balance | Yes | Not listed |
| Net worth over time | Yes | Not listed |
| Several ledgers, with copy and archive | Yes | Not listed |
| Many currencies with updated or hand-entered rates | Yes | Yes |
| Weekly, monthly and yearly budgets, for everything or one category | Yes | Yes |
| Budget carry-over | Yes | Not listed |
| Your own start day for the month | Not listed | Yes |
| Calendar view | Yes | Yes |
| Statistics by week, month, year or any dates | Yes | Yes |
| Breakdown by category, payee, tag and account | Yes | Yes |
| Comparison with the period before | Yes | Not listed |
| Year in review | Yes | Not listed |
| Recurring records and transfers | Yes | Yes |
| Templates | Yes | Yes |
| Installment purchases with interest | Yes | Not listed |
| Loans with four repayment methods and rate changes | Yes | Not listed |
| Savings: fixed, flexible, 52 weeks and 365 days | Yes | Not listed |
| Claims for money someone will pay back, including part payments | Yes | Not listed |
| Refunds linked to the original expense | Yes | Not listed |
| Tags, payees, places, notes and photos | Yes | Yes |
| Search with filters | Yes | Yes |
| Change or delete many records at once | Yes | Not listed |
| Entry by text, speech, and receipt or screenshot | Yes | Not listed |
| Siri, Shortcuts and links | Yes | Not listed |
| Shortcuts that find, change, delete and export records, back up, set budgets, switch ledger and delete everything at once | Not listed | Not listed |
| Home Screen and Lock Screen widgets | Yes | Yes |
| Passcode with Face ID and a delay | Yes | Yes |
| Hide amounts, dark mode, and opening straight to a new record | Yes | Not listed |
| Excel and CSV import, including iCost exports and WeChat Pay and Alipay bills | Yes | Not listed |
| Match every account to the balance shown in another app | Not listed | Not listed |
| Excel and CSV export | Yes | Yes |
| iCloud backup and restore, through a folder in iCloud Drive | Yes | Yes |
| Apple Pay payments recorded by a Shortcuts automation | Yes | Not listed |
| Syncing between devices through a shared iCloud Drive folder | Yes | Yes |
| Sharing with family through the same folder | Yes | Not listed |
| View and edit records, budgets, accounts and categories on a computer over Wi-Fi | Not listed | Yes |
| Apple Watch app | Yes | Not listed |
| Share a record as a picture | Yes | Not listed |
| English and Chinese interface | Yes | Not listed |
| Reminders to record, and before a card is due | Not listed | Not listed |
| Your own layout: colours, row size, icons, lettering, movable cards and tab order | Not listed | Not listed |
| Check GitHub for new versions and update through SideStore | Not listed | Not listed |

## Charts iCost doesn't list

Checked against iCost's App Store page and update history on 2026-12-28. Those name a pie chart, bar and line charts of income and expense, category details with the change from the month before, a comparison of years, a calendar and an asset trend. These are under Statistics, More charts:

- **Spending pace:** your running total against the period before and your budget, with a likely total
- **Money flow:** streams from each kind of income to each category
- **Spending map:** categories as tiles sized by spending, which open into subcategories
- **Daily heatmap:** a year of spending, one square for each day
- **When you spend:** average for each weekday, and a grid of weekdays and hours
- **Categories over time:** your biggest categories month by month, together or alone
- **What changed:** the categories that rose or fell most, over the same number of days
- **Savings rate:** the share of income you did not spend, month by month
- **Purchase sizes:** how many purchases fall in each price range

All of them answer to touch, and most lead to the records behind a part.

## Limits

These come from installing the app outside the App Store, without a paid Apple developer account.

- **Syncing** sends changes a few seconds after you make them and checks for others every 30 seconds while the app is open. iCloud Drive decides how fast the files travel. Nothing syncs while the app is closed. Apple's own live sync needs a paid account.
- **iCloud backup** goes to a folder you choose once in iCloud Drive, because Apple's automatic app storage in iCloud needs a paid account. It runs when you leave the app after a change, or from a Shortcuts automation with the Back Up Now action. App preferences such as reminders and the passcode are not in the backup.
- **Family sharing** covers everything in the shared folder. You can't share one ledger and keep another private.
- **The Apple Watch app** comes in its own IPA, `iRich-with-watch.ipa`. A free Apple ID or some installers may refuse it.
- **Computer editing** uses an unencrypted connection, protected by a code. Use it on Wi-Fi you trust. iRich has to stay open on the iPhone, because iOS stops the connection when you leave the app.
- **Recording Apple Pay payments** needs a one-time automation in the Shortcuts app. Apple gives apps no other way to see payments.
