# German (de)

How Dandelion's UI is translated into German, for anyone (or any agent) adding or changing a key in `app/locale/de`. Every key of `app/locale/en` must be here too, with the same placeholders, tags and plural forms (`test_translations_complete` in `test/lint_test.rb`).

## Keep exactly as they are

- **Placeholders and tokens:** `%{name}` placeholders, never translated or renamed. Also `%recipient.firstname%` style tokens, `[magic_tags]`, and `%-d %b`-style date format codes (translate only the words around them).
- **HTML:** tags and attributes. Translate the visible text inside tags and the `title`/`alt`/`placeholder` attribute text. Keep `href`, `class` and `onclick`, and keep entities like `&nbsp;` `&middot;` `&rarr;`.
- **Names:** brand and product names: Dandelion, Stripe, PayPal, GoCardless, Zapier, MCP, Bluesky, WhatsApp, Signal, Ethereum, Google, Luma, DeepWiki, iCal, CSV, OpenCollective.
- **Plurals:** `one:` and `other:` (and `zero:` if present). Translate each form.
- **Markdown and emoji:** where present.
- **Exact data:** values that are clearly not prose, such as a URL, an email address, a code sample or a CSV header that programs match.

## Style

- **Standard German** as used in Germany, natural and modern, like a well-made German website.
- **Addressing the user:** formal "Sie" (capitalised), never "du". "Melden Sie sich an", "Ihr Profil", "Sind Sie sicher?".
- **Labels:** buttons in the infinitive ("Speichern", "Löschen", "Veranstaltung erstellen"); short labels stay short.
- **Capitalisation:** German noun capitalisation; otherwise sentence case.
- **Compounds:** write German compounds as one word or with a hyphen ("Veranstaltungsseite", "Ticket-Typ" or "Tickettyp" — use "Tickettyp" consistently).
- **Gender:** prefer neutral wording ("Teilnehmende", "Mitglieder"); otherwise the generic form, no gender star.
- Not word-for-word: rephrase where German needs it, keeping the meaning and each sentence whole.

## Glossary (use these consistently)

| English | German |
|---|---|
| event | Veranstaltung |
| organisation | Organisation |
| gathering | Zusammenkunft |
| activity | Aktivität |
| local group | Lokalgruppe |
| host / co-host | Gastgeber / Mitgastgeber |
| facilitator | Facilitator |
| ticket / ticket type | Ticket / Tickettyp |
| order | Bestellung |
| donation | Spende |
| contribution | Beitrag |
| discount code | Rabattcode |
| waitlist | Warteliste |
| check in (verb) / check-in (noun) | einchecken / Check-in |
| feedback | Feedback |
| follower / follow / unfollow | Follower / folgen / nicht mehr folgen |
| member / membership | Mitglied / Mitgliedschaft |
| admin | Administrator |
| private session | Einzelsitzung |
| boost (an event) | hervorheben / Hervorhebung |
| mailer / pmail | Newsletter |
| sign in / sign out / sign up | anmelden / abmelden / registrieren |
| account / profile / dashboard | Konto / Profil / Übersicht |
| settings | Einstellungen |
| save / delete / edit / cancel | speichern / löschen / bearbeiten / abbrechen |
| timetable | Programm |
| rota / shift | Dienstplan / Schicht |
| team | Team |
| budget | Budget |
| inventory | Inventar |
| refund | Rückerstattung / erstatten |
| payout | Auszahlung |
| evergreen event | Dauerveranstaltung |
| upcoming / past | bevorstehend / vergangen |
| tag | Tag |
