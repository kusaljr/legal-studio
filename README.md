# Legal Blood

A desktop app for lawyers. It keeps their clients, and searches Nepal's Supreme Court, 18 high courts and benches, and 77 district
courts for a mudda number. Written in [Blood](https://github.com/anomalyco/blood) and built for macOS.

```sh
blood run                              # build and open the app
blood test                             # run the tests
blood build -o build/legal-blood       # make a binary
```

## Layout

| Folder | What's in it |
| --- | --- |
| `src/main.blood` | Opens the window and runs the main loop |
| `src/text.blood` | Nepali digits, dates and other text helpers |
| `src/courts/` | The list of courts, the requests to their websites and reading the replies |
| `src/clients/` | The clients, their saved cases, and keeping both on disk |
| `src/app/` | What the app knows (`state`), how it changes (`update`) and its outside work (`work`) |
| `src/view/` | The pages, the search bar, the court list, colors and fonts |
| `mac/page.m` | Shows the full judgment inside the window, in the layout the court gave it |

Tests sit next to the code they cover, in `*_tests.blood`. Every file is in `namespace legal_blood`,
so moving code between folders needs no other changes.

The full फैसला opens beside the case. The court's site asks for a CAPTCHA first, which the app shows
and the user types. macOS lays out Word files; PDFs and scans are shown as they are. The kind of
file is read from its contents, not its name. Downloads go in
a temporary folder that's removed when the app closes.

Saving a case adds a client named after its first party, or puts it with the client who already has
that name. Clients and saved फैसला files are kept in `~/Library/Application Support/Legal Blood`, so a
saved फैसला opens without a CAPTCHA.
