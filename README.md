# Legal Blood

A desktop app for lawyers. It keeps their clients and the clients' files, writes court papers and deeds with an AI, and searches Nepal's Supreme Court, 18 high courts and benches, and 77 district
courts for a mudda number. Written in [Blood](https://github.com/anomalyco/blood) and built for macOS.

```sh
blood run                              # build and open the app
blood test                             # run the tests
blood build -o build/legal-blood       # make a binary
mac/bundle.sh                          # make "build/Legal Blood.app"
```

## Layout

| Folder | What's in it |
| --- | --- |
| `src/main.blood` | Opens the window and runs the main loop |
| `src/text.blood` | Nepali digits, dates and other text helpers |
| `src/courts/` | The list of courts, the requests to their websites and reading the replies |
| `src/clients/` | The clients, their saved cases and files, and keeping them on disk |
| `src/ai/` | Finding and asking Claude Code, Codex and Antigravity, the court forms (`forms`), and turning an answer into a page (`draft`) |
| `src/google/` | Looking up the lawyer's firm on Google |
| `src/app/` | What the app knows (`state`), how it changes (`update`) and its outside work (`work`) |
| `src/view/` | The pages, the search bar, the court list, colors and fonts |
| `mac/page.m` | Shows a judgment or a file inside the window, edits drafts and prints |
| `mac/maps.m` | Shows Google Maps inside the window and reads a link's preview |
| `mac/files.m` | Choosing files, AirDrop, reading the text in them and their pictures |
| `mac/phone.m` | Shares a client's files with another device over Wi-Fi |
| `mac/icons/` | The app's icon, and the icons of Codex and Antigravity |

Tests sit next to the code they cover, in `*_tests.blood`. Every file is in `namespace legal_blood`,
so moving code between folders needs no other changes.

The full फैसला opens beside the case. The court's site asks for a CAPTCHA first, which the app shows
and the user types. macOS lays out Word files; PDFs and scans are shown as they are. The kind of
file is read from its contents, not its name. Downloads go in
a temporary folder that's removed when the app closes.

Saving a case adds a client named after its first party, or puts it with the client who already has
that name. Clients and saved फैसला files are kept in `~/Library/Application Support/Legal Blood`, so a
saved फैसला opens without a CAPTCHA.

## Files

A client's files are ordinary files in `files/<client>` inside that folder. Deleting one, or its client,
moves it to the Trash. Text is read on the Mac itself: typed text as it is, photos and scans with Apple's text
recognition, which can take a few minutes to start the first time.

**Link device** shows a QR code. Any phone or computer on the same Wi-Fi that opens it gets a page that sends photos and
files to the client and opens the ones already there. It's a small web server in the app, on only while the code is on
screen, with a new random key in the address each time. The connection isn't encrypted, so use a Wi-Fi network you trust. While the
code is up, files that arrive by AirDrop are added as well. If the Mac's firewall is on, it has to allow the app.

## Documents

Asked for a document, the AI writes it in the form the law sets, with anything it doesn't know left as a marked gap. It opens in
the client's files, where it can be edited and printed. Changes are saved as they're typed. A change asked of the AI becomes a new file.

A court paper prints on A4 with the margins of rule 6 of the Civil Procedure Rules 2075: one inch at the top and bottom, one
and a half on the left, half on the right, and three above the first page, in 12 point at 1.15 spacing. The forms come from the
[Civil Procedure Code 2074](https://daorukumeast.moha.gov.np/) (schedules 1, 9, 13 and 21), its
[rules](https://daodang.moha.gov.np/), schedule 45 of the Criminal Procedure Code 2074 and the
[Civil Code 2074](https://faolex.fao.org/docs/pdf/nep209663.pdf) (sections 383 to 405, 464, 477 and 478).
A lawyer has to check every document before it's used.

## AI

Settings turns on Claude Code, Codex and Antigravity. The app runs each maker's own command-line
tool, unmodified, with the sign-in the user already has in it. Signing in happens in Terminal, in the
tool's own way, and the app never reads, keeps or passes on a login. The tools run with their own
tools off, so they can only answer. A question goes out with the case's record, the text of its फैसला
if it's been opened or saved, the client's details and files, the lawyer's details from Settings, and the earlier questions. Claude Code
and Codex also get up to eight of the client's photos and scans as pictures.

Each maker's terms, as of January 2027, cover someone using their own account on their own Mac. Selling or
handing out the app needs another look: Anthropic asks for its
[commercial terms](https://code.claude.com/docs/en/legal-and-compliance), and OpenAI doesn't allow
[ChatGPT sign-in through Codex](https://developers.openai.com/codex/app-server) in commercial apps.

The icons are the makers' own, drawn unchanged. Codex and Antigravity come from
[OpenAI's](https://openai.com/brand/) and [Google's](https://antigravity.google/press/) published files.
Anthropic asks for [written permission](https://www.anthropic.com/legal/trademark-guidelines) to use its
logo, so the app doesn't include it: it shows the copy that Claude Code's VS Code extension put on the Mac,
or a plain symbol if there isn't one.

## Google Business

Settings → Google Business opens Google Maps inside the window. The lawyer searches for the firm, clicks it and
presses "Use this firm". There is no key, billing or sign-in.

- The app reads only the map's address, which holds the place's name and id. It doesn't read the page.
- The firm's address and photo come from the link's preview, the same one Messages shows.
- The firm's picture at the top of the window opens a menu with the firm's details and "Review QR". That shows
  clients a code that opens Google's page for writing a review, and sends its link through the Mac's share
  menu. Google asks the client to sign in before they write one.
- The map can't leave Google Maps.

The firm is kept in `settings.json` with the other settings, and its photo in `firm.jpg` beside it. "Change" removes both.
