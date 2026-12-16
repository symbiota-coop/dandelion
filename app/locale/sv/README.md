# Swedish (sv)

How Dandelion's UI is translated into Swedish, for anyone (or any agent) adding or changing a key in `app/locale/sv`. Every key of `app/locale/en` must be here too, with the same placeholders, tags and plural forms (`test_translations_complete` in `test/lint_test.rb`).

## Keep exactly as they are

- **Placeholders and tokens:** `%{name}` placeholders, never translated or renamed. Also `%recipient.firstname%` style tokens, `[magic_tags]`, and `%-d %b`-style date format codes (translate only the words around them).
- **HTML:** tags and attributes. Translate the visible text inside tags and the `title`/`alt`/`placeholder` attribute text. Keep `href`, `class` and `onclick`, and keep entities like `&nbsp;` `&middot;` `&rarr;`.
- **Names:** brand and product names: Dandelion, Stripe, PayPal, GoCardless, Zapier, MCP, Bluesky, WhatsApp, Signal, Ethereum, Google, Luma, DeepWiki, iCal, CSV, OpenCollective.
- **Plurals:** `one:` and `other:` (and `zero:` if present). Translate each form.
- **Markdown and emoji:** where present.
- **Exact data:** values that are clearly not prose, such as a URL, an email address, a code sample or a CSV header that programs match.

## Style

- **Standard Swedish** as used in Sweden, natural and modern, like a well-made Swedish website.
- **Addressing the user:** "du" (lowercase), never "Ni". "Logga in", "din profil", "Är du säker?".
- **Labels:** buttons in the imperative ("Spara", "Ta bort", "Skapa evenemang"); short labels stay short.
- **Capitalisation:** sentence case, as in the English. Days and months are lowercase.
- **Compounds:** write Swedish compounds as one word ("evenemangssida", "biljettyp"), never split them English-style.
- **Gender and neutrality:** prefer neutral wording.
- Not word-for-word: rephrase where Swedish needs it, keeping the meaning and each sentence whole.

## Glossary (use these consistently)

| English | Swedish |
|---|---|
| event | evenemang |
| organisation | organisation |
| gathering | sammankomst |
| activity | aktivitet |
| local group | lokalgrupp |
| host / co-host | värd / medvärd |
| facilitator | facilitator |
| ticket / ticket type | biljett / biljettyp |
| order | beställning |
| donation | donation |
| contribution | bidrag |
| discount code | rabattkod |
| waitlist | väntelista |
| check in (verb) / check-in (noun) | checka in / incheckning |
| feedback | feedback |
| follower / follow / unfollow | följare / följ / sluta följa |
| member / membership | medlem / medlemskap |
| admin | administratör |
| private session | privat session |
| boost (an event) | lyft / lyfta fram |
| mailer / pmail | nyhetsbrev |
| sign in / sign out / sign up | logga in / logga ut / registrera dig |
| account / profile / dashboard | konto / profil / översikt |
| settings | inställningar |
| save / delete / edit / cancel | spara / ta bort / redigera / avbryt |
| timetable | schema |
| rota / shift | schema / pass |
| team | team |
| budget | budget |
| inventory | inventarier |
| refund | återbetalning / återbetala |
| payout | utbetalning |
| evergreen event | återkommande evenemang |
| upcoming / past | kommande / tidigare |
| tag | tagg |
| download / upload | ladda ner / ladda upp |
