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
| `src/ai/` | Finding Claude Code, Codex and Antigravity, and asking them about a case |
| `src/app/` | What the app knows (`state`), how it changes (`update`) and its outside work (`work`) |
| `src/view/` | The pages, the search bar, the court list, colors and fonts |
| `mac/page.m` | Shows the full judgment inside the window, in the layout the court gave it |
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

## AI

Settings turns on Claude Code, Codex and Antigravity. The app runs each maker's own command-line
tool, unmodified, with the sign-in the user already has in it. Signing in happens in Terminal, in the
tool's own way, and the app never reads, keeps or passes on a login. The tools run with their own
tools off, so they can only answer. A question goes out with the case's record, the text of its फैसला
if it's been opened or saved, and the earlier questions about that case.

Each maker's terms, as of January 2027, cover someone using their own account on their own Mac. Selling or
handing out the app needs another look: Anthropic asks for its
[commercial terms](https://code.claude.com/docs/en/legal-and-compliance), and OpenAI doesn't allow
[ChatGPT sign-in through Codex](https://developers.openai.com/codex/app-server) in commercial apps.

The icons are the makers' own, drawn unchanged. Codex and Antigravity come from
[OpenAI's](https://openai.com/brand/) and [Google's](https://antigravity.google/press/) published files.
Anthropic asks for [written permission](https://www.anthropic.com/legal/trademark-guidelines) to use its
logo, so the app doesn't include it: it shows the copy that Claude Code's VS Code extension put on the Mac,
or a plain symbol if there isn't one.
